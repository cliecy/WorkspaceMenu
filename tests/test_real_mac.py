"""Whatever posts events, moves the pointer or changes this Mac does nothing in a test."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = ["WorkspaceMenu", "Sources", "Vendor/AeroSpace/Sources/AppBundle", "Vendor/AeroSpace/Sources/Common", "Vendor/Defi/Sources"]
REACHES = re.compile(
    r"\.post\(tap:|CGEventPost|CGWarpMouseCursorPosition\(|CGDisplayMoveCursorToPoint|CGAssociateMouseAndMouseCursorPosition"
    r"|NSPasteboard\.general|NSWorkspace\.shared\.open|CFPreferencesSet|SMAppService\.mainApp\.(un)?register|service\.register\("
    r"|CGRequestScreenCaptureAccess\(|kAXFrontmostAttribute as CFString, kCFBooleanTrue|NSRunningApplication\.current\.activate"
    r"|RegisterEventHotKey\(UInt32\(kVK_Escape|Sound\.output\.setVolume|URL\(filePath: (exec|\"/bin/bash\")\)"
    r"|(nsApp|\$0)\.(unhide|terminate)\(\)|^\s*activate\((options.*)?\)")
GUARD = re.compile(r"\bisUnitTest\b|\bisLeftAlone\b")
# Upstream's own menu, which the app doesn't show
KNOWN = {"Vendor/AeroSpace/Sources/AppBundle/ui/MenuBar.swift"}


def unguarded(text, near=25):
    """The lines that reach the Mac without a guard in the same function, above them or on the line."""
    lines = [re.sub(r"(^|\s)//.*", "", line) for line in text.splitlines()]
    found = []
    for number, line in enumerate(lines):
        if not REACHES.search(line):
            continue
        guarded = False
        for back in range(number, max(-1, number - near), -1):
            if GUARD.search(lines[back]):
                guarded = True
            if guarded or re.search(r"\bfunc |(?<!\.)\binit\(|@MainActor \(.*\{ \w+ in$", lines[back]):
                # A guard stands right after the first line of its function
                break
        if not guarded:
            found.append(f"{number + 1}: {line.strip()}")
    return found


class RealMacTests(unittest.TestCase):
    def test_every_place_asks_first(self):
        found = [f"{path.relative_to(ROOT)}:{line}" for folder in SOURCES for path in sorted((ROOT / folder).rglob("*.swift"))
                 if str(path.relative_to(ROOT)) not in KNOWN for line in unguarded(path.read_text(encoding="utf-8"))]
        self.assertEqual(found, [], "Ask isUnitTest (engine) or RealMac.isLeftAlone (app) first: the tests run on somebody's Mac")

    def test_what_is_found(self):
        self.assertEqual(unguarded("func a() {\n    if isUnitTest { return }\n    event.post(tap: .cghidEventTap)\n}"), [])
        self.assertEqual(unguarded("func a() {\n    if isUnitTest { return }\n}\nfunc b() {\n    event.post(tap: .cghidEventTap)\n}"),
                         ["5: event.post(tap: .cghidEventTap)"])
        self.assertEqual(unguarded("    // if isUnitTest\n    CGWarpMouseCursorPosition(point)"), ["2: CGWarpMouseCursorPosition(point)"])


if __name__ == "__main__":
    unittest.main()
