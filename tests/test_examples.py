"""Offline tests. Python 3.11+ for mappings, macOS and Swift for the menu."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess as sp
import tempfile
import tomllib
import unittest

project = Path(__file__).resolve().parents[1]
root = project / "examples"
cfg = tomllib.loads((root / "aerospace.toml").read_text())
keys = cfg["mode"]["main"]["binding"]
groups = json.loads((root / "karabiner/workspace.json").read_text())["rules"]
src = (project / "WorkspaceMenu/Menu.swift").read_text()
keyboard = (1241, 41169)
mice = [(13652, 62891), (14391, 16422)]


def matches(device, key, aero=1, menu=1, selected=None):
    """Return *all* matches, so overlapping rules fail the tests."""
    state = {"mpanda_aero": aero, "mpanda_menu": menu}

    def applies(condition):
        if condition["type"] == "device_if":
            return any((i["vendor_id"], i["product_id"]) == device
                       for i in condition["identifiers"])
        if condition["type"] == "variable_if":
            return state[condition["name"]] == condition["value"]
        raise ValueError(condition)

    output = []
    for group in groups if selected is None else selected:
        for rule in group["manipulators"]:
            source = rule["from"]
            if source.get("key_code", source.get("pointing_button")) != key:
                continue
            if all(map(applies, rule.get("conditions", []))):
                output.extend(rule["to"])
    return output


def legacy_command(binding):
    action = {"alt-tab": "next", "alt-shift-tab": "prev", "alt-i": "overview"}[binding]
    return f'/bin/bash "$HOME/.config/aerospace/karabiner/workspace.sh" {action}'


class Mapping(unittest.TestCase):
    def test_keyboard(self):
        # The two left_command variants are installation alternatives.
        for choice, target in [(3, {"apple_vendor_top_case_key_code": "keyboard_fn"}),
                               (4, {"key_code": "left_option"})]:
            active = groups[:3] + [groups[choice]]
            self.assertEqual(matches(keyboard, "left_command", selected=active), [target])
            for key, value in [("left_option", "left_command"), ("right_option", "right_command"),
                               ("right_command", "right_option"), ("caps_lock", "left_option")]:
                self.assertEqual(matches(keyboard, key, selected=active), [{"key_code": value}])
            self.assertEqual(matches(keyboard, "application", selected=active),
                             [{"apple_vendor_top_case_key_code": "keyboard_fn"}])
        self.assertFalse(matches(keyboard, "left_command", selected=groups[:3]))

    def test_isolation(self):
        for device in [(1452, 1), (14391, 16433), (13652, 62771)]:
            for key in ["caps_lock", "left_command", "right_option", "button3", "button4", "button5"]:
                for aero in (0, 1):
                    self.assertFalse(matches(device, key, aero))
        for group in groups:
            for rule in group["manipulators"]:
                devices = [c for c in rule["conditions"] if c["type"] == "device_if"]
                self.assertEqual(len(devices), 1)
                ids = {(i["vendor_id"], i["product_id"]) for i in devices[0]["identifiers"]}
                self.assertEqual(ids, set(mice) if "pointing_button" in rule["from"] else {keyboard})

    def test_mouse(self):
        notify = "/usr/bin/notifyutil -p local.cliecy.WorkspaceMenu.next"
        for device in mice:
            for menu in (0, 1):
                for aero in (0, 1):
                    self.assertEqual(matches(device, "button3", aero, menu),
                                     [{"consumer_key_code": "ac_desktop_show_all_windows"}])
                self.assertEqual(matches(device, "button4", 1, menu), [{"key_code": "left_option"}])
                self.assertEqual(matches(device, "button5", 1, menu),
                                 [{"shell_command": notify if menu else legacy_command("alt-tab")}])
                for key, direction in [("button4", "right"), ("button5", "left")]:
                    self.assertEqual(matches(device, key, 0, menu),
                                     [{"key_code": direction + "_arrow", "modifiers": ["left_control"]}])

    def test_shortcuts(self):
        self.assertEqual(keys["alt-g"], keys["alt-shift-slash"])
        for i in range(10):
            for mod, cmd in [("", "workspace"), ("shift-", "move-node-to-workspace --focus-follows-window"),
                             ("ctrl-", "move-node-to-workspace")]:
                self.assertEqual(keys[f"alt-{mod}{i}"], cmd + " " + str(i or 10))
        for key, direction in zip("hjkl", ["left", "down", "up", "right"]):
            for mod, cmd in [("", "focus"), ("shift-", "move"), ("ctrl-", "join-with")]:
                self.assertRegex(keys["alt-" + mod + key], "^" + cmd + " .*" + direction + "$")
        self.assertEqual(keys["alt-enter"], "exec-and-forget open -a cmux")
        self.assertEqual(keys["alt-f"], "fullscreen")
        self.assertEqual(keys["alt-t"], "layout floating tiling")
        self.assertEqual(keys["alt-esc"], "mode service")
        self.assertEqual(cfg["mode"]["service"]["binding"]["esc"], ["reload-config", "mode main"])

    def test_monitor_fallbacks(self):
        self.assertEqual(cfg["persistent-workspaces"], list(map(str, range(1, 11))) + ["S"])
        assignments = cfg["workspace-to-monitor-force-assignment"]
        for monitors, expected in [
            (["Display A", "Display B", "built-in display", "main"],
             ["Display A"] * 4 + ["Display B"] * 3 + ["built-in display"] * 3),
            (["built-in display", "main"], ["main"] * 5 + ["built-in display"] * 5),
            (["main"], ["main"] * 10),
        ]:
            for n, display in enumerate(expected, 1):
                found = next(m for pattern in assignments[str(n)]
                             for m in monitors if re.search(pattern, m, re.I))
                self.assertEqual(found, display)

    def test_startup(self):
        self.assertTrue(cfg["start-at-login"] and cfg["auto-reload-config"])
        self.assertEqual(cfg["gaps"]["outer"], dict.fromkeys(["top", "bottom", "left", "right"], 10))
        self.assertEqual(cfg["after-startup-command"], [])
        self.assertEqual(keys["alt-tab"], "workspace --wrap-around next")
        self.assertEqual(keys["alt-shift-tab"], "workspace --wrap-around prev")
        self.assertNotIn("karabiner/", str(keys))
        for script in ["karabiner-sync.sh", "karabiner/workspace.sh"]:
            sp.run(["/bin/bash", "-n", root / script], check=True)
        for value in [*keys.values(), *cfg["after-startup-command"]]:
            if isinstance(value, str) and value.startswith("exec-and-forget "):
                self.assertNotIn("/Users/", value)
                sp.run(["/bin/sh", "-n", "-c", value.removeprefix("exec-and-forget ")], check=True)


class Local(unittest.TestCase):
    """Run the real shell commands with isolated command-line stand-ins."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="Workspace tests ")
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        config = self.base / ".config/aerospace"
        config.parent.mkdir()
        config.symlink_to(root, target_is_directory=True)
        self.env = dict(HOME=temp.name, TMPDIR=temp.name, PATH=temp.name + ":/usr/bin:/bin",
                        AEROSPACE_CLI=str(self.base / "fake AeroSpace"),
                        KARABINER_CLI=str(self.base / "fake Karabiner"))
        self.executable("fake AeroSpace", r"""
case "$*" in
    "subscribe mode-changed") printf '%s\n' "$EVENTS" ;;
    "list-monitors --mouse --format %{monitor-id}") echo "${MONITOR-2}" ;;
    "list-workspaces --monitor 2 --visible --format %{workspace}") echo "$CURRENT" ;;
    "list-workspaces --monitor 2 --empty no --format %{workspace}") printf '%s\n' "$OCCUPIED" ;;
    "workspace "*) echo "$2" ;;
    "list-windows --all --format A|%{workspace}|%{app-name}") printf '%s\n' "$WINDOWS" ;;
    "list-workspaces --all --format W|"*) printf '%s\n' "$SPACES" ;;
    *) echo "Unexpected call: $*" >&2; exit 64 ;;
esac
""")
        self.executable("fake Karabiner", 'test "$1" = --set-variables\necho "$2" >> "$HOME/states"')
        self.executable("osascript", 'while [ "$1" != -- ]; do shift; done\nrequest=$2\necho "$request"')
        if not shutil.which("shlock", path=self.env["PATH"]):
            self.executable("shlock", 'test ! -e "$4"\necho "$2" > "$4"')

    def executable(self, name, body):
        path = self.base / name
        path.write_text("#!/bin/sh\nset -eu\n" + body + "\n")
        path.chmod(0o700)

    def run_command(self, cmd, **env):
        return sp.check_output(["/bin/sh", "-c", cmd], env={**self.env, **env},
                               text=True, timeout=5).strip()

    def test_sync(self):
        sync = '/bin/bash "$HOME/.config/aerospace/karabiner-sync.sh"'
        events = [
            '{"_event":"mode-changed","mode":"main"}',
            '{"_event":"mode-changed","mode":"service"}',
            '{"_event":"mode-changed"}',
            '{"_event":"focus-changed"}',
            '{"_event": "mode-changed", "mode": "main"}',
        ]
        self.run_command(sync, EVENTS="\n".join(events))
        states = (self.base / "states").read_text().splitlines()
        self.assertEqual([json.loads(s)["mpanda_aero"] for s in states], [1, 1, 0, 1, 0])
        self.assertFalse(list(self.base.glob("*.lock")))

    def test_cycle(self):
        # Unsorted inputs, wrap-around, scratchpad, empty and singleton cases.
        for occupied, current, forward, backward in [
            ("10 8 3", "8", "10", "3"), ("3 1", "2", "3", "1"),
            ("1 3", "3", "1", "1"), ("10 1 3", "1", "3", "10"),
            ("8 10", "S", "8", "10"), ("6", "6", "", ""),
            ("6", "5", "6", "6"), ("", "8", "", ""),
        ]:
            for binding, answer in [("alt-tab", forward), ("alt-shift-tab", backward)]:
                with self.subTest(binding=binding, current=current, occupied=occupied):
                    value = self.run_command(legacy_command(binding), CURRENT=current,
                                             OCCUPIED="\n".join(occupied.split() + ["S", "notes"]))
                    self.assertEqual(value, answer)
        self.assertEqual(self.run_command(legacy_command("alt-tab"), MONITOR=""), "")

    def test_overview(self):
        result = self.run_command(legacy_command("alt-i"), WINDOWS="A|6|cmux\nA|6|cmux\nA|6|Finder",
                                  SPACES="W|2|6|true|true|Display B\nW|1|1|true|false|Display A\nW|2|5|false|false|Display B")
        self.assertEqual(result, "Display A\n● 1   —\n\nDisplay B\n    5   —\n◆ 6   cmux · Finder")


if __name__ == "__main__":
    unittest.main()
