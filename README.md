# Startup Folder (azyu)

Personal fork of [FuzzyIdeas/StartupFolder](https://github.com/FuzzyIdeas/StartupFolder), modified on 2026-12-28 under the [GPLv3](LICENSE).

This build tracks scripts by their child process. Events from unrelated apps can't mark a running script as terminated. A relaunch clears the previous exit code and ignores late notifications from the previous process.

### Build and test on macOS

Use Xcode with the macOS SDK. These commands build a locally signed app and run the tests without opening the app.

```sh
xcodebuild -project StartupFolder.xcodeproj -scheme StartupFolder -configuration Release -destination 'platform=macOS' -derivedDataPath build -onlyUsePackageVersionsFromResolvedFile build
xcodebuild -project StartupFolder.xcodeproj -scheme StartupFolderTests -destination 'platform=macOS' -derivedDataPath build -onlyUsePackageVersionsFromResolvedFile test
```

Copy `build/Build/Products/Release/StartupFolder-azyu.app` to `~/Applications`. The app and its login agent use `io.github.azyu.StartupFolder`. Rebuild to update this fork. It has no Sparkle updater.

### Run anything at startup

Login launch is off by default. Both versions use `~/Startup`, so disable the original app's **Settings → Launch agent** before enabling the same setting in this fork. Check macOS **System Settings → General → Login Items & Extensions** if permission is required.

If another launcher already started a script that uses `exec`, the script path can disappear from the command line. Wait until the next login before starting that item in this fork.

You can place **apps**, **scripts**, **Shortcuts**, **links**, and really anything you want in the folder.

![Startup Folder UI](https://lowtechguys.com/static/img/startupfolder-ui.png)

### Drag and drop

- **Apps** can be dragged with `Command-Option` to create an *alias*
- **Links** can be dragged directly from the browser address bar
- **Shortcuts** simply need an empty file named `Shortcut Name.shortcut`
- **scripts** can be written directly inside the folder

The app also provides a convenient interface that helps you *choose apps*, *pick Shortcuts*, *create scripts* and manage the startup items.


### Launch apps hidden

Startup Folder can launch apps **hidden** at startup, and also force hide those apps that insist on showing a window anyway.

This is useful for apps that you want to have available in the background for when you'll use them later.


### Keep alive

![keep alive modes](https://files.lowtechguys.com/startupfolder-keep-alive-modes_2.png)

The app can keep apps and scripts alive by **relaunching** them if they crash. This is useful for apps that are not well-behaved and crash often.

A **crash loop detection** mechanism is built-in to detect when an app or script crashes too often and stop relaunching it.


### Efficient logging

Script logs are kept in a separate temporary file for each script. This way, memory is not clogged with logs from previous runs and files will be automatically deleted by the OS when needed or after a reboot.

Logs can be viewed directly from the app interface, with separate buttons for `stdout` and `stderr`.
