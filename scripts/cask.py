#!/usr/bin/env python3
"""Put a published version into the Homebrew cask.

  cask.py Casks/workspacemenu.rb VERSION SHA256 ZIP

Until version 3 is promoted the cask holds version 2 only. The first version 3 turns it into two versions:
version 3 where it can run, version 2 on every other Mac. After that each line changes only its own entries.
It edits that one file and nothing else.
"""
import re
import sys
from pathlib import Path

URL = "https://github.com/cliecy/WorkspaceMenu/releases/download/v#{version}/"
# Homebrew's own on_sequoia cannot tell 15.3 from 15.4, where version 3 would install but not open.
TWO_LINES = """\
  # Version 3 needs Apple silicon and macOS {minimum}. Every other Mac stays on version 2.
  on_arm do
    if MacOS.full_version >= "{minimum}"
{three}
    else
{two}
    end
  end
  on_intel do
{two_intel}
  end
"""
# Without this, Homebrew takes the highest version tag for the newest version of both, and its audit fails.
LIVECHECK = """
  livecheck do
    url :url
    regex(/^v?(#{version.major}(?:\\.\\d+)+)$/i)
  end
"""
SYSTEMS = {"15": ":sequoia", "26": ":tahoe"}
ENTRY = re.compile(r'^( *)version "([^"]+)"\n\1sha256 "([0-9a-f]{64})"\n', re.M)


def entry(version, sha256, url, system, indent):
    """`depends_on` belongs to each version: Homebrew's audit compares it with the app it downloads."""
    return (f'{indent}version "{version}"\n{indent}sha256 "{sha256}"\n\n{indent}url "{url}"\n\n'
            f'{indent}depends_on macos: {system}')


def number(version):
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise SystemExit(f"{version}: Homebrew gets stable versions only.")
    return tuple(int(n) for n in version.split("."))


def update(text, version, sha256, zip_name):
    new = number(version)
    if not re.fullmatch(r"[0-9a-f]{64}", sha256):
        raise SystemExit("Expected a SHA-256.")
    three = new[0] >= 3
    entries = ENTRY.findall(text)
    if not entries:
        raise SystemExit("The cask has no version and sha256 that belong together.")
    mine = [v for _, v, _ in entries if (number(v)[0] >= 3) == three]
    if any(number(v) > new for v in mine):
        raise SystemExit(f"The cask already has {max(mine, key=number)}. Refusing a downgrade to {version}.")
    if mine:
        if zip_name.replace(version, "#{version}") not in text:
            raise SystemExit(f"The cask does not download {zip_name}. Change its url by hand first.")

        def swap(m):
            if (number(m[2])[0] >= 3) != three:
                return m[0]
            return f'{m[1]}version "{version}"\n{m[1]}sha256 "{sha256}"\n'
        return ENTRY.sub(swap, text)
    if not three:
        raise SystemExit("The cask has no version 2 to update.")
    # The first version 3: `text` is the cask of 2.x, with one version for every Mac.
    minimum = re.fullmatch(r"WorkspaceMenu-%s-macOS([\d.]+)-arm64\.zip" % re.escape(version), zip_name)
    old = re.compile(r'^  version "([^"]+)"\n  sha256 "([0-9a-f]{64})"\n\n  url "([^"]+)"\n', re.M)
    needs = re.compile(r"^  depends_on macos: (:\w+)\n\n", re.M)
    home = re.compile(r'^  homepage "[^"]+"\n', re.M)
    system = SYSTEMS.get(minimum[1].split(".")[0]) if minimum else None
    if not system or any(len(part.findall(text)) != 1 for part in (old, needs, home)):
        raise SystemExit("Cannot turn this cask into one with two versions. Edit it by hand.")
    old_system = needs.search(text)[1]

    def two_lines(m):
        two = (m[1], m[2], m[3], old_system)
        url = URL + f"WorkspaceMenu-#{{version}}-macOS{minimum[1]}-arm64.zip"
        return TWO_LINES.format(minimum=minimum[1], three=entry(version, sha256, url, system, " " * 6),
                                two=entry(*two, " " * 6), two_intel=entry(*two, " " * 4)) + "\n"
    text = needs.sub("", text)
    if "  livecheck do\n" not in text:
        text = home.sub(lambda m: m[0] + LIVECHECK, text)
    text = old.sub(two_lines, text)
    return re.sub(r"\n\n\n+", "\n\n", text)


if __name__ == "__main__":
    if len(sys.argv) != 5:
        raise SystemExit(__doc__)
    path = Path(sys.argv[1])
    path.write_text(update(path.read_text(encoding="utf-8"), *sys.argv[2:]), encoding="utf-8")
