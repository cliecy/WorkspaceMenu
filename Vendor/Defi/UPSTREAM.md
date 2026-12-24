# Defi in WorkspaceMenu

Parts of [Defi](https://github.com/qeude/Defi) by Quentin Eude, under its [MIT license](LICENSE), taken from commit `d908b15bce01ded67b1e0f2e1e394a6055aef4de` (2026-12-24, 27 commits after v0.19.0).

## Files

[files.txt](files.txt) lists every file taken, with its original git blob hash. The paths are the same as in Defi.

- `DefiModel` and `DefiCore`: the column strip's maths and the types it uses, complete. Their tests are complete too.

They are built with Defi's own settings (Swift 6 mode, macOS 15.4), without the strict memory safety and isolation flags of the engine.

## Patches

None yet. Each change to a listed file goes into a numbered patch in `patches/` and gets a line here.

## Checks

`python3 scripts/check_defi.py` undoes the patches on a copy and compares every file with its original hash. `make test` runs it. With `--upstream <clone of Defi>` it also compares the hashes themselves with that clone.
