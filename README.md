<p align="center">
  <img src="assets/WorkspaceMenu.png" width="88" height="88" alt="">
</p>

# WorkspaceMenu for AeroSpace

[简体中文](README.zh-CN.md) · [Releases](https://github.com/cliecy/WorkspaceMenu/releases) · [MIT](LICENSE)

See the apps on each [AeroSpace](https://github.com/nikitabobko/AeroSpace) workspace and switch workspaces with one click in the macOS menu bar. If you use multiple displays, the bar shows which workspace is visible on each screen.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/overview-dark.png">
  <img src="assets/overview-light.png" width="964" alt="WorkspaceMenu for AeroSpace showing 11 workspaces across three displays">
</picture>

The preview uses sample workspaces. The blue tile has focus. Teal tiles are visible on other displays.

## Using WorkspaceMenu

- **Click a workspace** in the menu bar to switch to it.
- **Left-click the paper plane** to open the main window. Browse workspaces by display, search by app or workspace name, then click a result to switch.
- **Right-click anywhere on the strip** to pause or resume AeroSpace, open or reload its configuration, or choose **App icons**, **Numbers**, or **Visible only**.

If space is tight, open **Menu bar** in the main window to set a maximum width. The interface follows your system language and supports English and Simplified Chinese.

## Install 0.1.0

Use macOS 14 or later and a running copy of [AeroSpace 0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) or a compatible version with `aerospace subscribe --all`. Keep your existing AeroSpace configuration. If WorkspaceMenu is already running, right-click its menu bar item and quit it before updating.

### From source

Install Xcode 16 or later with Swift 6, then run these commands in Terminal.

```sh
git clone https://github.com/cliecy/WorkspaceMenu.git
cd WorkspaceMenu
make install
```

This builds for your Mac, installs `~/Applications/WorkspaceMenu.app`, and opens it. When updating an existing installation, the installer saves a dated backup beside the app.

### From a release ZIP

Download the universal macOS ZIP from [Releases](https://github.com/cliecy/WorkspaceMenu/releases), unzip it, and move `WorkspaceMenu.app` to `~/Applications`. Open the app there. The build uses an ad hoc signature and has no Apple notarization. If macOS blocks it, use the source build above.

## Menu bar setup

### Automatic handoff

The [optional AeroSpace patch](integrations/README.md) hides the native menu after WorkspaceMenu connects and restores it when WorkspaceMenu exits. It requires a custom AeroSpace build. The standard WorkspaceMenu ZIP leaves AeroSpace unchanged.

### Other AeroSpace builds

**Keep AeroSpace’s own icon enabled on stock 0.22.1-Beta.** Turning off AeroSpace in System Settings → Menu Bar can quit the window manager.

If your AeroSpace build includes [PR #2380](https://github.com/nikitabobko/AeroSpace/pull/2380), you can use WorkspaceMenu as the only workspace indicator. Place the following line at the top level of your AeroSpace configuration, before the first TOML section, and reload it. Set the value back to `true` to restore the icon.

```toml
show-menu-bar-icon = false
```

Stock 0.22.1-Beta does not recognize this key. See [AeroSpace discussion #2072](https://github.com/nikitabobko/AeroSpace/discussions/2072) for background.

- [Move WorkspaceMenu closer to the clock](docs/position.md)
- [Start with AeroSpace or add optional keyboard and mouse shortcuts](examples/README.md)

## Quit or uninstall

Right-click the menu bar item and choose **Quit WorkspaceMenu**.

To uninstall, restore AeroSpace’s icon if you hid it, [remove any startup commands or shortcuts you added](examples/README.md#undo--恢复), and move `~/Applications/WorkspaceMenu.app` to the Trash.

[Contributing and tests](CONTRIBUTING.md) · [MIT license](LICENSE)
