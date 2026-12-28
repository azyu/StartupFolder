import AppKit
import XCTest

private final class WorkspaceApplication: NSRunningApplication, @unchecked Sendable {
    var testBundleID: String?
    override var bundleIdentifier: String? { testBundleID }
    override var isTerminated: Bool { false }
    override var launchDate: Date? { nil }
    override var processIdentifier: pid_t { -1 }
}

final class ProcessTrackingTests: XCTestCase {
    @MainActor
    private func makeScript(_ command: String = "exec /bin/sleep 30", runner: String = "/bin/sh", name: String = UUID().uuidString) throws -> StartupItem {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try "#!\(runner)\n\(command)\n".write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return StartupItem(url: url, startProcessInfoFetching: false)
    }

    @MainActor
    func testUnbundledApplicationCannotTakeOverRunningScript() throws {
        let script = try makeScript()
        SM.startupItems = [script]
        defer { SM.startupItems = [] }
        script.launch()
        let child = try XCTUnwrap(script.process)
        defer { if child.isRunning { child.terminate() } }

        let delegate = AppDelegate()
        let unrelated = WorkspaceApplication()
        let key = #keyPath(NSWorkspace.runningApplications)
        delegate.observeValue(forKeyPath: key, of: NSWorkspace.shared, change: [.newKey: [unrelated]], context: nil)
        XCTAssertNil(script.app)
        delegate.observeValue(forKeyPath: key, of: NSWorkspace.shared, change: [.oldKey: [unrelated]], context: nil)

        XCTAssertEqual(script.status, .running)
        XCTAssertNil(script.endTime)
        XCTAssertTrue(child.isRunning)
    }

    @MainActor
    func testBundledApplicationStillTracksLaunchAndTermination() throws {
        let item = StartupItem(url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), startProcessInfoFetching: false)
        SM.startupItems = [item]
        defer { SM.startupItems = [] }
        let app = WorkspaceApplication()
        app.testBundleID = try XCTUnwrap(item.bundleIdentifier)
        let delegate = AppDelegate()
        let key = #keyPath(NSWorkspace.runningApplications)

        delegate.observeValue(forKeyPath: key, of: NSWorkspace.shared, change: [.newKey: [app]], context: nil)
        XCTAssertEqual(item.status, .running)
        delegate.observeValue(forKeyPath: key, of: NSWorkspace.shared, change: [.oldKey: [app]], context: nil)
        XCTAssertEqual(item.status, .terminated)
    }

    @MainActor
    func testStaleStatusCannotLaunchASecondChild() throws {
        let script = try makeScript()
        script.launch()
        let first = try XCTUnwrap(script.process)
        defer {
            if first.isRunning { first.terminate() }
            if let second = script.process, second !== first, second.isRunning { second.terminate() }
        }

        script.status = .terminated
        script.launch()

        XCTAssertTrue(script.process === first)
        XCTAssertTrue(script.canTerminate)
        XCTAssertTrue(first.isRunning)
    }

    @MainActor
    func testRelaunchClearsPreviousExitCode() async throws {
        let script = try makeScript()
        script.launch()
        defer { if let child = script.process, child.isRunning { child.terminate() } }
        let stopped = await script.terminate()
        XCTAssertTrue(stopped)
        XCTAssertEqual(script.exitCode, SIGTERM)
        XCTAssertNotNil(script.endTime)

        script.launch()

        XCTAssertEqual(script.status, .running)
        XCTAssertNil(script.exitCode)
        XCTAssertNil(script.endTime)
    }

    @MainActor
    func testLateTerminationCannotOverwriteReplacement() async throws {
        let script = try makeScript()
        script.launch()
        let first = try XCTUnwrap(script.process)
        defer { if let child = script.process, child.isRunning { child.terminate() } }

        script.forceTerminate()
        // Keep the main actor busy until the first child exits so its callback arrives after launch.
        for _ in 0 ..< 1000 where first.isRunning { usleep(1000) }
        XCTAssertFalse(first.isRunning)
        script.launch()
        let replacement = try XCTUnwrap(script.process)
        XCTAssertFalse(replacement === first)
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertTrue(replacement.isRunning)
        XCTAssertEqual(script.status, .running)
        XCTAssertNil(script.exitCode)
        XCTAssertNil(script.endTime)
    }

    @MainActor
    func testRescanPreservesManagedProcessRuntime() throws {
        let script = try makeScript("/bin/sleep 1\nexit 0")
        script.launch()
        let child = try XCTUnwrap(script.process)
        defer { if child.isRunning { child.terminate() } }
        let start = try XCTUnwrap(script.startTime)

        script.fetchProcessInfo(url: script.url, type: script.type)

        XCTAssertTrue(child.isRunning)
        XCTAssertEqual(script.startTime, start)
    }

    @MainActor
    func testShortLivedScriptReportsItsOwnOutputAndExitStatus() async throws {
        let script = try makeScript("echo done\nexit 7")
        script.launch()
        for _ in 0 ..< 100 where script.exitCode == nil {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(script.status, .failed)
        XCTAssertEqual(script.exitCode, 7)
        XCTAssertEqual(script.readStdout(), "done\n")
        XCTAssertNotNil(script.endTime)
    }

    @MainActor
    func testReadingScriptDoesNotCountAsRunningIt() throws {
        let script = try makeScript()
        let reader = Process()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        reader.arguments = ["-f", script.url.path]
        reader.standardOutput = FileHandle.nullDevice
        try reader.run()
        defer { if reader.isRunning { reader.terminate() } }

        script.fetchProcessInfo(url: script.url, type: script.type)

        XCTAssertEqual(script.status, .notStarted)
        XCTAssertFalse(script.canTerminate)
    }

    private func runScript(_ url: URL, arguments: [String] = []) throws -> Process {
        let shell = Process()
        let output = Pipe()
        shell.executableURL = url
        shell.arguments = arguments
        shell.standardInput = Pipe()
        shell.standardOutput = output
        try shell.run()
        addTeardownBlock { if shell.isRunning { shell.terminate() } }
        XCTAssertEqual(output.fileHandleForReading.availableData, Data("ready\n".utf8))
        return shell
    }

    @MainActor
    func testRescanFindsInterpreterRunningScriptWithSpecialCharacters() throws {
        for runner in ["/bin/zsh", "/usr/bin/env zsh"] {
            let script = try makeScript("echo ready\nread -r line", runner: runner, name: "실행 (\(UUID()))+")
            let shell = try runScript(script.url)

            script.fetchProcessInfo(url: script.url, type: script.type)

            XCTAssertEqual(script.pid, shell.processIdentifier, runner)
            XCTAssertEqual(script.status, .running, runner)
        }
    }

    @MainActor
    func testRescanFindsSymlinkTargetWithArguments() throws {
        let target = try makeScript("echo ready\nread -r line")
        let link = target.url.appendingPathExtension("alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target.url)
        defer { try? FileManager.default.removeItem(at: link) }
        let script = StartupItem(url: link, startProcessInfoFetching: false)
        let shell = try runScript(target.url.resolvingAliasOrSymlink, arguments: ["--verbose"])

        script.fetchProcessInfo(url: script.url, type: script.type)

        XCTAssertEqual(script.pid, shell.processIdentifier)
        XCTAssertEqual(script.status, .running)
    }

    @MainActor
    func testRescanIgnoresDifferentScriptWithSameNamePrefix() throws {
        let script = try makeScript()
        let other = try makeScript("echo ready\nread -r line", name: script.name + " copy")
        _ = try runScript(other.url)

        script.fetchProcessInfo(url: script.url, type: script.type)

        XCTAssertEqual(script.status, .notStarted)
        XCTAssertFalse(script.canTerminate)
    }
}
