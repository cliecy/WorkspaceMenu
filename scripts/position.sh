#!/bin/sh
# Optional macOS 27 workaround. Read only unless --right or --restore is explicit.
set -eu
umask 077
exec python3 -I - "$@" <<'PY'
import json, math, plistlib, subprocess, sys
from pathlib import Path

home = Path.home() / "Library"
prefs = home / "Group Containers/com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist"
backup = home / "Application Support/WorkspaceMenu/position.json"
group = "TrailingItemPreferredPositions"
keys = {"status:WorkspaceMenu::Item-0", "status:local.cliecy.WorkspaceMenu::Item-0",
        "local.cliecy.WorkspaceMenu::Item-0"}


def valid(value):
    return type(value) in (int, float) and math.isfinite(value) and value >= 0


def position():
    if prefs.is_symlink():
        sys.exit("Refusing a linked preferences file.")
    data = plistlib.loads(prefs.read_bytes())
    entries = data.get(group) if isinstance(data, dict) else None
    matches = keys.intersection(entries) if isinstance(entries, dict) else set()
    if len(matches) != 1:
        sys.exit("Expected exactly one WorkspaceMenu position. Try Command-drag first.")
    key = matches.pop()
    if not valid(entries[key]):
        sys.exit("Unexpected position type or value.")
    return key, entries[key]


def main(args):
    if args not in ([], ["--right"], ["--restore"]):
        sys.exit("Usage: scripts/position.sh [--right | --restore]")
    version = subprocess.check_output(["sw_vers", "-productVersion"], text=True)
    if version.split(".")[0].strip() != "27":
        sys.exit("This optional workaround supports macOS 27 only.")
    key, current = position()
    print(f"{key} = {current}")
    if not args:
        return
    restore = args == ["--restore"]
    if not restore and current == 1:
        return
    if backup.is_symlink():
        sys.exit("Refusing a linked backup.")
    if restore or backup.exists():
        saved = json.loads(backup.read_text())
        if not isinstance(saved, dict) or saved.get("key") != key or not valid(saved.get("value")):
            sys.exit("Missing or mismatched position in backup.")
        original = saved["value"]
        if current not in (1, original):
            sys.exit("Position changed outside this script. Leaving it untouched.")
    else:
        original = current
        backup.parent.mkdir(parents=True, exist_ok=True)
        with backup.open("x") as out:
            json.dump({"key": key, "value": original}, out)
    target = original if restore else 1.0
    if position() != (key, current):
        sys.exit("Position changed during the check. No write attempted.")
    if current != target:
        path = group + "." + key.replace(".", r"\.")
        kind = "-integer" if type(target) is int else "-float"
        subprocess.run(["plutil", "-replace", path, kind, str(target), str(prefs)], check=True)
        if position() != (key, target):
            sys.exit("Could not verify the new position. The backup was kept.")
    if restore:
        backup.unlink()
    print(f"WorkspaceMenu position = {target}. Sign out and back in if needed.")


try:
    main(sys.argv[1:])
except (OSError, ValueError, plistlib.InvalidFileException, subprocess.SubprocessError) as error:
    sys.exit(f"WorkspaceMenu: {error}")
PY
