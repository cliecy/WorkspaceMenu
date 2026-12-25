"""The website's two languages stay in step, and everything a page points to exists."""
from html.parser import HTMLParser
from pathlib import Path
import plistlib
import re
import unittest
from fnmatch import fnmatch

project = Path(__file__).resolve().parents[1]
site = project / "site"
REPO = "https://github.com/cliecy/WorkspaceMenu"
# Not releases/latest: that mark stays on version 2, which runs on every Mac (AGENTS.md "Two lines").
V2, V3 = REPO + "/releases?q=v2", REPO + "/releases?q=v3"
HOME = "https://cliecy.github.io/WorkspaceMenu/"


class Page(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.path, self.shape, self.ids, self.links, self.lang = path, [], [], [], None
        self.feed(path.read_text(encoding="utf-8"))

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "html":
            self.lang = a["lang"]
        # Inline marks may differ between languages; the structure may not.
        if tag not in ("br", "kbd", "code", "mark", "ins"):
            self.shape.append((tag, a.get("id"), a.get("class"), a.get("data-k"), a.get("data-lay")))
        if a.get("id"):
            self.ids.append(a["id"])
        self.links += [a[k] for k in ("href", "src", "content") if a.get(k) and (k != "content" or a[k].startswith("http"))]


class Site(unittest.TestCase):
    def setUp(self):
        self.pages = [Page(site / "index.html"), Page(site / "zh/index.html")]

    def test_both_languages_have_the_same_structure(self):
        en, zh = self.pages
        self.assertEqual((en.lang, zh.lang), ("en", "zh-Hans"))
        self.assertEqual(en.shape, zh.shape)

    def test_links_and_files_exist(self):
        for page in self.pages:
            self.assertEqual(len(page.ids), len(set(page.ids)))
            for link in page.links:
                with self.subTest(page=page.path.parent.name, link=link):
                    target = link.partition("#")[0]
                    if link.startswith("#"):
                        self.assertIn(link[1:], page.ids)
                    elif target.startswith(REPO + "/blob/main/"):
                        self.assertTrue((project / target.removeprefix(REPO + "/blob/main/")).is_file())
                    elif target.startswith(HOME):
                        path = site / target.removeprefix(HOME)
                        self.assertTrue((path / "index.html" if path.is_dir() else path).is_file())
                    elif target.startswith("http"):
                        self.assertIn(target, (REPO, V2, V3))
                    else:
                        path = page.path.parent / target
                        self.assertTrue((path / "index.html" if path.is_dir() else path).is_file())

    def test_install_command_matches_the_readme(self):
        command = "brew install --cask cliecy/tap/workspacemenu"
        self.assertIn(command, (project / "README.md").read_text(encoding="utf-8"))
        for page in self.pages:
            self.assertIn(command, page.path.read_text(encoding="utf-8"))

    def test_every_way_to_try_what_is_new_is_there(self):
        """The buttons beside the news and the scenes they play have the same names."""
        script = (site / "main.js").read_text(encoding="utf-8")
        scenes = set(re.findall(r"^  (\w+): (?:MOM|\{async play)", script.partition("const TRY = {")[2].partition("\n}\n")[0], re.M))
        for page in self.pages:
            self.assertEqual(set(re.findall(r'data-try="(\w+)"', page.path.read_text(encoding="utf-8"))), scenes)

    def test_nothing_comes_from_elsewhere(self):
        """No outside fonts, scripts or trackers, and no film before somebody presses play."""
        for page in self.pages:
            text = page.path.read_text(encoding="utf-8")
            self.assertNotRegex(text, r'<(?:script|img|iframe|video|source)[^>]+src="(?:https?:)?//')
            self.assertNotRegex(text, r"<(?:video|iframe)")
        self.assertNotRegex((site / "style.css").read_text(encoding="utf-8"), r"@import|url\(['\"]?(?:https?:)?//")


class Readme(unittest.TestCase):
    """The READMEs are posters; their pictures and links, and those of the install guide, exist."""

    def targets(self, name):
        text = (project / name).read_text(encoding="utf-8")
        return ["".join(pair) for pair in re.findall(r'\]\(([^)\s]+)\)|(?:href|src)="([^"]+)"', text)]

    def test_links_and_pictures_exist(self):
        for name in ("README.md", "README.zh-CN.md", "docs/install.md", "docs/install.zh-CN.md"):
            for link in self.targets(name):
                target = link.partition("#")[0]
                if target and not target.startswith("http"):
                    with self.subTest(file=name, target=target):
                        self.assertTrue(((project / name).parent / target).exists())

    def test_both_languages_show_the_same(self):
        shapes = [[re.sub(r"\.zh-CN|-zh\b|-en\b|zh/$|#.*", "", link) for link in self.targets(name)]
                  for name in ("README.md", "README.zh-CN.md")]
        self.assertGreater(len(shapes[0]), 10)
        self.assertEqual(*shapes)


class Requirements(unittest.TestCase):
    """What a Mac needs, as Info.plist has it, wherever somebody reads it before downloading. Whoever has an older
    macOS or an Intel Mac is sent to version 2."""
    minimum = plistlib.loads((project / "WorkspaceMenu/Info.plist").read_bytes())["LSMinimumSystemVersion"]
    guides = ["docs/install", "docs/getting-started", "docs/manual"]
    english = ["README.md", "site/index.html", *(g + ".md" for g in guides)]
    chinese = ["README.zh-CN.md", "site/zh/index.html", *(g + ".zh-CN.md" for g in guides)]

    def text(self, name):
        return (project / name).read_text(encoding="utf-8")

    def test_every_page_says_what_version_3_needs(self):
        for name in self.english + self.chinese:
            with self.subTest(file=name):
                text = self.text(name)
                chip = "Apple silicon" if name in self.english else "Apple 芯片"
                near = [line for line in text.splitlines() if f"macOS {self.minimum}" in line and chip in line]
                self.assertTrue(near)
                # Any other version is an older macOS that needs version 2, never a minimum.
                others = re.findall(r"macOS (\d+(?:\.\d+)?)(?:\+| or later| 或更高| 及以上)", text)
                self.assertEqual(set(others), {self.minimum})
                self.assertNotRegex(text, r"universal archive|通用版|Apple silicon and Intel|和 Intel 都能用")

    def test_older_macs_are_sent_to_version_2(self):
        for name in self.english + self.chinese:
            with self.subTest(file=name):
                said = "the last" if name in self.english else "最后一个版本"
                lines = [line for line in self.text(name).splitlines() if V2 in line and "Intel" in line and said in line]
                # The website says it under the headline, under "New in 3.0" and in the questions.
                self.assertEqual(len(lines), 3 if name.startswith("site") else 1)

    def test_the_checksum_command_finds_the_zip(self):
        """The name that scripts/package.sh gives the ZIP of this version."""
        name = re.search(r'^name="(.+)"$', self.text("scripts/package.sh"), re.M)[1]
        name = name.replace("$version", "3.0.0").replace("$minimum", self.minimum)
        for guide in ("docs/install.md", "docs/install.zh-CN.md"):
            with self.subTest(file=guide):
                text = self.text(guide)
                command = re.search(r"shasum -a 256 -c (\S+)", text)[1]
                self.assertTrue(fnmatch(name + ".sha256", command), command)
                self.assertRegex(text, re.escape(name).replace(r"3\.0\.0", "<[^>]+>"))


if __name__ == "__main__":
    unittest.main()
