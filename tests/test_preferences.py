"""No test and no picture tool leaves preferences in ~/Library/Preferences."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def misnamed(text):
    """The lines that make preferences under a name that isn't from testSuite()."""
    named = {}  # What each name was given last
    found = []
    for number, line in enumerate(text.splitlines(), 1):
        code = re.sub(r"(^|\s)//.*", "", line)
        for name, value in re.findall(r"\blet (\w+)(?:: String)? = ([^,;]+)", code):
            named[name] = value.startswith("testSuite(")
        for argument in re.findall(r"\bsuiteName:\s*(.*)", code):
            name = re.match(r"\w+", argument)
            if not argument.startswith("testSuite(") and not (name and named.get(name[0])):
                found.append(f"{number}: {line.strip()}")
    return found


class PreferencesTests(unittest.TestCase):
    def test_every_suite_is_from_the_helper(self):
        files = [*ROOT.glob("tests/**/*.swift"), *ROOT.glob("tools/**/*.swift"), *ROOT.glob("Vendor/AeroSpace/Sources/AppBundleTests/**/*.swift")]
        found = [f"{path.relative_to(ROOT)}:{line}" for path in files for line in misnamed(path.read_text(encoding="utf-8"))]
        self.assertEqual(found, [], "Name the suite with testSuite() (tests/TestDefaults.swift), or its file stays in ~/Library/Preferences")

    def test_what_is_found(self):
        for text in ['UserDefaults(suiteName: "Tests.\\(UUID())")!', 'let suite = "Tests"\nlet d = UserDefaults(suiteName: suite)!',
                     'let suite = testSuite("a")\nlet suite = "b"\nUserDefaults(suiteName: suite)', "UserDefaults(suiteName: name())"]:
            self.assertEqual(len(misnamed(text)), 1, text)
        for text in ['let suite = testSuite("a"), d = UserDefaults(suiteName: suite)!', 'UserDefaults(suiteName: testSuite("a"))',
                     'let suite = testSuite("a")\nUserDefaults(suiteName: suite + ".empty")']:
            self.assertEqual(misnamed(text), [], text)


if __name__ == "__main__":
    unittest.main()
