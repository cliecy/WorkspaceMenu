#!/usr/bin/env python3
"""Prove that Vendor/Defi is the original Defi code apart from the listed patches.

Vendor/Defi/files.txt names the upstream commit and the git blob hash of every file we took.
The patches in Vendor/Defi/patches are undone on a copy, then every file must have its original hash.
A Swift file that is neither listed nor under one of our own folders (OURS) is an error.

With --upstream <clone>, the hashes themselves are checked against that clone of Defi, and every
block we copied into our own files (between "// defi: <path>" and "// defi: end") must appear word
for word in the upstream file it names.
"""
import argparse
import fnmatch
import hashlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

VENDOR = Path(__file__).resolve().parent.parent / "Vendor" / "Defi"
OURS = ["Sources/DefiConfig/*", "Sources/DefiMacOS/WorkspaceMenu/*", "Tests/WorkspaceMenu/*"]
BLOCK = re.compile(r"^// defi: (?!end$)(\S+)\n(.*?)^// defi: end$", re.M | re.S)


def blob_hash(data):
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def listed_files(vendor):
    commit, files = None, {}
    for line in (vendor / "files.txt").read_text(encoding="utf-8").splitlines():
        if line.startswith("commit "):
            commit = line.split()[1]
        elif line and not line.startswith("#"):
            digest, path = line.split(None, 1)
            files[path] = digest
    return commit, files


def ours(path):
    return any(fnmatch.fnmatchcase(path, pattern) for pattern in OURS)


def check(vendor=VENDOR):
    """Returns the problems found, an empty list when everything matches."""
    _, files = listed_files(vendor)
    present = {p.relative_to(vendor).as_posix() for folder in ("Sources", "Tests")
               for p in (vendor / folder).rglob("*") if p.is_file() and p.name != ".DS_Store"}
    problems = [f"{p}: not in files.txt" for p in sorted(present - set(files)) if not ours(p)]
    problems += [f"{p}: missing" for p in sorted(files) if not (vendor / p).is_file()]
    if problems:
        return problems
    with tempfile.TemporaryDirectory() as tmp:
        for path in files:
            target = Path(tmp) / path
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(vendor / path, target)
        for patch in sorted((vendor / "patches").glob("*.patch"), reverse=True):
            done = subprocess.run(["git", "apply", "-R", "--whitespace=nowarn", str(patch)],
                                  cwd=tmp, capture_output=True, text=True)
            if done.returncode:
                return [f"{patch.name}: does not match the files: {done.stderr.strip()}"]
        return [f"{path}: differs from the original by more than the listed patches"
                for path, digest in files.items() if blob_hash((Path(tmp) / path).read_bytes()) != digest]


def check_upstream(clone, vendor=VENDOR):
    commit, files = listed_files(vendor)

    def git(*args):
        return subprocess.run(["git", "-C", str(clone), *args], check=True, capture_output=True).stdout.decode()

    tree = {}
    for line in git("ls-tree", "-r", commit).splitlines():
        meta, path = line.split("\t", 1)
        tree[path] = meta.split()[2]
    problems = [f"{path}: files.txt does not have upstream's hash" for path, digest in files.items()
                if tree.get(path) != digest]
    blocks = 0
    for source in sorted((vendor / "Sources").rglob("*.swift")):
        name = source.relative_to(vendor).as_posix()
        if not ours(name):
            continue
        for path, text in BLOCK.findall(source.read_text(encoding="utf-8")):
            blocks += 1
            if path not in tree or text.strip("\n") not in git("show", f"{commit}:{path}"):
                problems.append(f"{name}: a block is not a copy of {path}: {text.strip().splitlines()[0]}")
    return problems, blocks


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--upstream", metavar="CLONE", help="also compare with a clone of Defi")
    args = parser.parse_args(argv)
    problems = check()
    commit, files = listed_files(VENDOR)
    patches = len(list((VENDOR / "patches").glob("*.patch")))
    summary = f"Vendor/Defi: {len(files)} files are Defi {commit[:10]} with {patches} listed patches."
    if args.upstream:
        more, blocks = check_upstream(args.upstream)
        problems += more
        summary += f" The clone agrees, and {blocks} copied blocks are word for word."
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    print(summary)
    return 0


if __name__ == "__main__":
    sys.exit(main())
