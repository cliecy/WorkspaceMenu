"""scripts/check_defi.py must notice any change to Defi's files that no listed patch explains."""
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import check_defi  # noqa: E402


class DefiVendorTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.vendor = Path(self.tmp.name) / "Defi"
        shutil.copytree(ROOT / "Vendor" / "Defi", self.vendor)

    def test_the_repository_matches(self):
        self.assertEqual(check_defi.check(), [])

    def test_an_edit_is_found(self):
        path = self.vendor / "Sources/DefiCore/Layout.swift"
        path.write_text(path.read_text(encoding="utf-8") + "\n", encoding="utf-8")
        self.assertEqual(len(check_defi.check(self.vendor)), 1)
        self.assertIn("Sources/DefiCore/Layout.swift", check_defi.check(self.vendor)[0])

    def test_an_unlisted_or_missing_file_is_found(self):
        (self.vendor / "Sources/DefiCore/New.swift").write_text("", encoding="utf-8")
        (self.vendor / "LICENSE").unlink()
        self.assertEqual(check_defi.check(self.vendor),
                         ["Sources/DefiCore/New.swift: not in files.txt", "LICENSE: missing"])


if __name__ == "__main__":
    unittest.main()
