"""A build of the 3.0 line calls itself 3.0.0, also while Info.plist still has the number of a published 2.x."""
from pathlib import Path
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest

project = Path(__file__).resolve().parents[1]
INFO = "WorkspaceMenu/Info.plist"


class BuildVersion(unittest.TestCase):
    def test_a_2x_number_becomes_3_0_0(self):
        for version, want in [("2.1.1", "3.0.0"), ("2.99.0", "3.0.0"), ("3.0.0", "3.0.0"), ("3.0.0-beta.2", "3.0.0-beta.2"),
                              ("3.1.4", "3.1.4"), ("10.0.0", "10.0.0")]:
            done = subprocess.run(["bash", "scripts/version.sh", version], cwd=project, capture_output=True, text=True, check=True)
            self.assertEqual(done.stdout, want + "\n")

    @unittest.skipUnless(shutil.which("plutil"), "builds need macOS")
    def test_build_sh_gives_it_to_the_app_and_the_command_line(self):
        """The real build.sh with a compiler that only shows what it links in, up to the Info.plist of the bundle."""
        root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, root)
        shutil.copytree(project / "scripts", root / "scripts")
        (root / "WorkspaceMenu").mkdir()
        shutil.copy(project / INFO, root / INFO)
        swift = root / "swift"
        swift.write_text('#!/bin/bash\nif [[ $* == *--show-bin-path* ]]; then echo "$PWD"; exit; fi\n'
                         'for a in "$@"; do if [[ $a == */build-info.txt ]]; then head -n 1 "$a" > linked; fi; done\n', encoding="utf-8")
        # The bundle stops once its Info.plist is there: what follows needs real executables.
        bundle = root / "scripts/bundle.sh"
        text = bundle.read_text(encoding="utf-8")
        self.assertEqual(text.count("cp LICENSE "), 1)
        bundle.write_text(text.replace("cp LICENSE ", 'cp "$contents/Info.plist" bundled.plist; exit 0; cp LICENSE '), encoding="utf-8")
        for name in ("swift", "WorkspaceMenu.bin", "aerospace"):
            (root / name).touch()
            (root / name).chmod(0o755)
        build = (root / "scripts/build.sh").read_text(encoding="utf-8")
        (root / "scripts/build.sh").write_text(build.replace('"$bin/WorkspaceMenu"', '"$bin/WorkspaceMenu.bin"'), encoding="utf-8")
        env = {k: v for k, v in os.environ.items() if k != "WORKSPACEMENU_VERSION"}
        done = subprocess.run(["bash", "scripts/build.sh", "native"], cwd=root, env={**env, "SWIFT_EXECUTABLE": str(swift)},
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        source = plistlib.loads((project / INFO).read_bytes())
        bundled = plistlib.loads((root / "bundled.plist").read_bytes())
        version = bundled["CFBundleShortVersionString"]
        self.assertGreaterEqual(int(version.split(".")[0]), 3)
        self.assertEqual((root / "linked").read_text(encoding="utf-8"), version + "\n")
        self.assertEqual({**source, "CFBundleShortVersionString": version}, bundled)


if __name__ == "__main__":
    unittest.main()
