"""The website's two languages stay in step, and everything a page points to exists."""
from html.parser import HTMLParser
from pathlib import Path
import re
import unittest

project = Path(__file__).resolve().parents[1]
site = project / "site"
REPO = "https://github.com/cliecy/WorkspaceMenu"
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
                        self.assertIn(target, (REPO, REPO + "/releases/latest"))
                    else:
                        path = page.path.parent / target
                        self.assertTrue((path / "index.html" if path.is_dir() else path).is_file())

    def test_install_command_matches_the_readme(self):
        command = "brew install --cask cliecy/tap/workspacemenu"
        self.assertIn(command, (project / "README.md").read_text(encoding="utf-8"))
        for page in self.pages:
            self.assertIn(command, page.path.read_text(encoding="utf-8"))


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


if __name__ == "__main__":
    unittest.main()
