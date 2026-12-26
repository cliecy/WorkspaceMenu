# Install, update and remove WorkspaceMenu

[简体中文](install.zh-CN.md) · [README](../README.md) · [Getting Started](getting-started.md) · [User Manual](manual.md)

WorkspaceMenu 3 needs macOS 15.4 or later and a Mac with Apple silicon. AeroSpace is built in, so there is nothing else to install and no config file to write.

**On an older macOS, such as macOS 14, or on an Intel Mac, use version 2.** It is the last version for these Macs. Homebrew installs it there by itself; the ZIP is under [version 2 releases](https://github.com/cliecy/WorkspaceMenu/releases?q=v2).

## Homebrew

Run `brew install --cask cliecy/tap/workspacemenu`. For updates, run `brew update && brew upgrade --cask cliecy/tap/workspacemenu`. WorkspaceMenu can stay open: Homebrew quits it and opens it again after the upgrade. If it says the app did not quit, quit it and open it again yourself.

Homebrew verifies the download. To adopt an identical manual installation, use `brew install --cask --adopt cliecy/tap/workspacemenu`. If the files differ, keep using ZIP updates to avoid overwriting a local build.

## ZIP

1. Download `WorkspaceMenu-<version>-macOS15.4-arm64.zip` and its matching `.sha256` file from the newest [version 3 release](https://github.com/cliecy/WorkspaceMenu/releases?q=v3) that isn’t a test version (beta). Keep both in Downloads.
2. In Terminal, verify the archive before unzipping it. Continue only if you see `OK`.

   ```sh
   cd "$HOME/Downloads"
   shasum -a 256 -c WorkspaceMenu-*-arm64.zip.sha256
   ```

   For version 2, download `WorkspaceMenu-<version>-macOS-universal.zip` from the newest [version 2 release](https://github.com/cliecy/WorkspaceMenu/releases?q=v2) and check `WorkspaceMenu-*-macOS-universal.zip.sha256` instead.

3. Unzip the archive, drag the entire `WorkspaceMenu.app` into `/Applications` or `~/Applications`, and open it there. The command examples in these guides assume `~/Applications`.

## First launch

The release is **self-signed and not notarized by Apple**. If macOS can’t verify the developer, close the warning. Only if you trust the download, open **System Settings → Privacy & Security**, scroll to **Open Anyway** for WorkspaceMenu and confirm **Open**. See [Apple’s instructions](https://support.apple.com/en-us/102445).

**Stop** if the checksum fails or macOS reports damage or malicious software. Don’t override that warning. Download again from the official release and recheck the checksum, or build from reviewed source.

WorkspaceMenu then opens its setup card. [Getting Started](getting-started.md#step-1-complete-the-first-launch-setup-card) walks through it, including the Accessibility permission.

## Updating

Before you replace the app with one from a ZIP, quit WorkspaceMenu. With [Homebrew](#homebrew) it can stay open. If you already have an AeroSpace configuration, review its `after-startup-command` entries before choosing built-in tiling — they can run shell scripts on your Mac.

Homebrew and the ZIP deliver the same self-signed app without Apple notarization. If window control stops after upgrading from 1.3.1 or earlier or switching to a local build, quit the app, remove and re-add WorkspaceMenu under **System Settings → Privacy & Security → Accessibility** (**Device Control and Data Access** in macOS 27.0 to 27.2, **System & App Protection Override** from 27.3), enable it and reopen. Windows that stayed at the edge of the screen come back with that start. Subsequent updates with the same signing identity can usually retain permission.

[Check for updates](manual.md#check-for-updates) describes the built-in update check.

## From source

Requires macOS 15.4 or later on Apple silicon, Xcode with the macOS SDK, and [Swift 6.4.2](../.swift-version). Swift Package Manager fetches pinned dependencies on the first build.

```sh
git clone https://github.com/cliecy/WorkspaceMenu.git
cd WorkspaceMenu
make install
```

This builds for your Mac, installs `~/Applications/WorkspaceMenu.app` (keeping a timestamped backup if replacing a previous build), and opens it.

> **Tip for source builders:** Run `./scripts/local-signing.sh` once per Mac to create a local `"WorkspaceMenu Local Signing"` certificate in your login keychain. Future rebuilds will use it automatically so macOS can usually retain Accessibility permission across updates.

## Quit or uninstall

Click **Quit** in the panel, or press **`⌘Q`** in the panel or main window. Built-in tiling stops and all managed windows return into view (Stage Manager is restored if WorkspaceMenu turned it off). This needs the permission, so quit before you remove it; otherwise the windows of other workspaces stay at the edge of the screen. With a **Separate AeroSpace app**, AeroSpace keeps running unless you choose **Quit AeroSpace…** in **Settings → General** and confirm.

To uninstall, [undo any optional shortcuts](../examples/README.md#undo--恢复) and move `WorkspaceMenu.app` to the Trash. Keep your `aerospace.toml` if you still use standalone AeroSpace.
