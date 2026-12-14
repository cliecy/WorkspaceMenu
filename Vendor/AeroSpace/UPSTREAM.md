# AeroSpace in WorkspaceMenu

WorkspaceMenu embeds the [AeroSpace v0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) core at `381b3e2b6436024636138a3df11d2922860b1830` with both changes from [PR #2411](https://github.com/nikitabobko/AeroSpace/pull/2411). The upstream commits `19982d04` and `f62c20c7` render the menu label into a bitmap and skip redundant updates. Their local equivalents are `de9c169d` and `698c5d3e`. The import used `git archive` at `698c5d3eba572aebfc44ff12deebd3355c03964f`.

The snapshot contains AppBundle, Cli, Common, Macros, PrivateApi, the default configuration and [MIT license](LICENSE.txt). The [dependency notices](legal/third-party-license/) are from the same snapshot. WorkspaceMenu supplies the app entry point and menu. The standalone menu toggle from [PR #2380](https://github.com/nikitabobko/AeroSpace/pull/2380) and the two-process handoff are omitted.

## Integration changes

- The embedded server and bundled CLI use `/tmp/local.cliecy.WorkspaceMenu-<user>.sock`. Set `WORKSPACEMENU_EXTERNAL=1` on the CLI to address the standard AeroSpace socket. Debug builds leave the separate AeroSpace server alone.
- Standard AeroSpace configuration paths remain in use. By default, hooks receive `AEROSPACE_CLI` and the app’s `Contents/Helpers` directory first on `PATH`. Explicit `exec.env-vars` and `inherit-env-vars = false` take precedence.
- Normal termination restores managed windows through `workspaceMenuWillQuit()`. The host leaves existing accessibility grants and legacy AeroSpace login items intact. Runtime error reports point to [WorkspaceMenu issues](https://github.com/cliecy/WorkspaceMenu/issues).
- The default configuration comes from the app bundle. A parse-only entry point supports the host’s `--check-config` command without running hooks or starting a window manager.
