#!/usr/bin/env python3
"""Decide what a release is, where it comes from and how it is published. AGENTS.md "Two lines" has the rules.

  find          for the Release workflow: the release commits that wait for publishing, as one JSON list
  tag TAG       for scripts/release.sh: commit, branch, CI artifact and ZIP name of vX.Y.Z or vX.Y.Z-beta.N
  marks TAG     the flags `gh release edit` publishes TAG with, and whether Homebrew gets it

It only reads: git, and GitHub through `gh`. It never tags, uploads, publishes or changes a file.
"""
import argparse
import io
import json
import re
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

REPO = "cliecy/WorkspaceMenu"
PLIST = "WorkspaceMenu/Info.plist"
LINE_2X = "release/2.x"
VERSION = re.compile(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-beta\.([1-9]\d*))?")


class Refused(Exception):
    """A release that must not happen, with the reason."""


def parse(version):
    """(major, minor, patch, beta) with beta None for a stable version."""
    m = VERSION.fullmatch(version)
    if not m:
        raise Refused(f"{version} is neither X.Y.Z nor X.Y.Z-beta.N.")
    return tuple(None if g is None else int(g) for g in m.groups())


def package(version, minimum):
    """(CI artifact, ZIP name) of a version built for `minimum`. The update checker of 2.x reads what a release
    needs from the ZIP's name, so version 2 and version 3 must never swap names or builds."""
    major = parse(version)[0]
    if major < 3:
        if int(minimum.split(".")[0]) != 14:
            raise Refused(f"Version {version} is built for macOS {minimum}, but version 2 is for macOS 14 and both "
                          f"chips. This is 3.0 code: the next version here is 3.0.0, and version 2 goes on in {LINE_2X}.")
        return "WorkspaceMenu-universal", f"WorkspaceMenu-{version}-macOS-universal.zip"
    if tuple(int(n) for n in minimum.split(".")) < (15, 4):
        raise Refused(f"Version {version} is built for macOS {minimum}, but version 3 needs macOS 15.4 or later.")
    return "WorkspaceMenu-arm64", f"WorkspaceMenu-{version}-macOS{minimum}-arm64.zip"


def marks(version, releases):
    """How to publish `version`, given what is published.

    A beta is a pre-release for good. Version 3 stays a pre-release until the owner has promoted one
    (scripts/release.sh --promote): only then do the update checker of 2.x and Homebrew offer it. The Latest mark
    is all that copies up to 2.1.0 look at, so it never moves between version 2 and version 3 by itself."""
    major, _, _, beta = parse(version)
    public = [r for r in releases if not r["isDraft"] and not r["isPrerelease"]]
    if beta or (major >= 3 and not any(is_3(r["tagName"]) for r in public)):
        return {"flags": "--prerelease --latest=false", "homebrew": False}
    latest = next((r["tagName"] for r in public if r["isLatest"]), None)
    same_line = latest is None and major < 3 or latest is not None and is_3(latest) == (major >= 3)
    return {"flags": "--latest" if same_line else "--latest=false", "homebrew": True}


def is_3(tag):
    m = re.match(r"v?(\d+)\.", tag)
    return bool(m) and int(m[1]) >= 3


def out(*command, check=True):
    done = subprocess.run(command, capture_output=True, text=True)
    if done.returncode and check:
        raise Refused(f"{' '.join(command[:4])}… failed: {done.stderr.strip()}")
    return done.stdout.strip() if done.returncode == 0 else None


def releases(repo):
    fields = "tagName,isDraft,isPrerelease,isLatest"
    return json.loads(out("gh", "release", "list", "-R", repo, "--limit", "1000", "--json", fields))


def branch_exists(branch):
    """Asks GitHub: a clone can still have a branch that was deleted there."""
    return bool(out("git", "ls-remote", "--heads", "origin", f"refs/heads/{branch}"))


def tag_exists(tag):
    return bool(out("git", "ls-remote", "--tags", "origin", f"refs/tags/{tag}"))


def plist_at(sha):
    text = out("git", "show", f"{sha}:{PLIST}")

    def value(key):
        m = re.search(r"<key>%s</key>\s*<string>([^<]*)</string>" % key, text)
        if not m:
            raise Refused(f"{key} not found in {PLIST} at {sha}")
        return m[1]
    return value("CFBundleShortVersionString"), value("LSMinimumSystemVersion")


def release_commit(branch):
    """The last commit pushed to `branch` that changed Info.plist. First parents only: what a merge brings in was
    never the tip of this branch, and a commit of `next` must not become a release."""
    return out("git", "log", "-1", "--first-parent", "--format=%H", f"origin/{branch}", "--", PLIST)


def check_notes(sha, version):
    """The release commit's own script must find the notes, as it will when the release is made."""
    files = out("git", "ls-tree", "--name-only", sha, "--", "scripts", "CHANGELOG.md", "CHANGELOG-3.0.md", PLIST)
    data = subprocess.run(["git", "archive", sha, *files.splitlines()], capture_output=True, check=True)
    with tempfile.TemporaryDirectory() as folder:
        with tarfile.open(fileobj=io.BytesIO(data.stdout)) as tar:
            tar.extractall(folder, filter="data")
        out(sys.executable, "-B", str(Path(folder) / "scripts/prepare_release.py"), "--root", folder, "notes", version)


def ci_run(repo, sha):
    """(id, status, conclusion) of the CI run for the push of `sha`, or None."""
    line = out("gh", "run", "list", "-R", repo, "--workflow", "ci.yml", "--commit", sha, "--event", "push",
               "--limit", "1", "--json", "databaseId,status,conclusion",
               "--jq", '.[0] // empty | "\\(.databaseId) \\(.status) \\(.conclusion)"')
    return tuple((line + " ").split(" ")[:3]) if line else None


def waiting(repo, branch, by_hand):
    """The release of `branch` that CI has passed and nobody has tagged, or None."""
    sha = release_commit(branch)
    version, minimum = plist_at(sha)
    tag = f"v{version}"
    if tag_exists(tag):
        print(f"{branch}: {tag} already exists. Nothing to release.", file=sys.stderr)
        return None
    if parse(version)[3]:
        raise Refused(f"{branch}: Info.plist says {version}. A beta is tagged with scripts/release.sh, never merged.")
    if branch == LINE_2X and parse(version)[0] > 2:
        raise Refused(f"{branch}: {version} does not belong on this branch.")
    artifact, zip_name = package(version, minimum)
    check_notes(sha, version)
    run = ci_run(repo, sha)
    if run is None and by_hand:
        raise Refused(f"No CI run for the release commit {sha}")
    if run is None or run[1] != "completed":
        # CI for an earlier commit can finish while the release commit's own CI is still running.
        print(f"::notice::CI for the release commit {sha} ({branch}) has not finished; its completion releases {tag}.",
              file=sys.stderr)
        return None
    if run[2] != "success":
        raise Refused(f"CI for the release commit {sha} concluded {run[2]}")
    return {"sha": sha, "version": version, "tag": tag, "run": run[0], "branch": branch,
            "artifact": artifact, "zip": zip_name}


def find(repo, by_hand=False):
    """(releases, errors). A mistake on one line does not hold up the other."""
    found, errors = [], []
    for branch in ("main", LINE_2X):
        if not branch_exists(branch):
            continue
        try:
            release = waiting(repo, branch, by_hand)
            if release:
                found.append(release)
        except Refused as error:
            errors.append(str(error))
    return found, errors


def plan_tag(repo, tag):
    if not tag.startswith("v"):
        raise Refused("Usage: vX.Y.Z or vX.Y.Z-beta.N")
    version = tag[1:]
    major, minor, patch, beta = parse(version)
    if beta and major < 3:
        raise Refused("Version 2 gets fixes only, no betas.")
    if beta:
        branch = "next" if branch_exists("next") else "main"
    else:
        branch = LINE_2X if major < 3 and branch_exists(LINE_2X) else "main"
    exists = tag_exists(tag)
    if exists:
        out("git", "fetch", "--quiet", "--force", "origin", f"refs/tags/{tag}:refs/tags/{tag}")
        sha = out("git", "rev-parse", f"{tag}^{{commit}}")
        if out("git", "merge-base", "--is-ancestor", sha, f"origin/{branch}", check=False) is None:
            raise Refused(f"{tag} is not on {branch}.")
    else:
        sha = out("git", "rev-parse", f"origin/{branch}") if beta else release_commit(branch)
    built, minimum = plist_at(sha)
    if beta:
        if tag_exists(f"v{major}.{minor}.{patch}"):
            raise Refused(f"v{major}.{minor}.{patch} is already out. The next beta is for a later version.")
    elif built != version:
        raise Refused(f'{branch} is at {built}, not {version}. Merge the "Release {version}" PR first.')
    artifact, zip_name = package(version, minimum)
    if not exists:
        check_notes(sha, version)
        run = ci_run(repo, sha)
        if run is None or run[1:] != ("completed", "success"):
            state = "not started" if run is None else run[2] or run[1]
            raise Refused(f"CI on {sha} ({branch}) has not passed ({state}). Try again when it is green.")
    return {"version": version, "sha": sha, "branch": branch, "exists": "yes" if exists else "no",
            "beta": "yes" if beta else "no", "artifact": artifact, "zip": zip_name}


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--repo", default=REPO)
    sub = p.add_subparsers(dest="cmd", required=True)
    f = sub.add_parser("find")
    f.add_argument("--by-hand", action="store_true", help="a missing CI run is an error, not a reason to wait")
    for name in ("tag", "marks"):
        sub.add_parser(name).add_argument("tag")
    args = p.parse_args(argv)
    try:
        if args.cmd == "find":
            found, errors = find(args.repo, args.by_hand)
            print("releases=" + json.dumps(found))
            for error in errors:
                print(f"::error::{error}", file=sys.stderr)
            return 1 if errors and not found else 0
        if args.cmd == "marks":
            how = marks(args.tag.removeprefix("v"), releases(args.repo))
            print(f"flags={how['flags']}\nhomebrew={'yes' if how['homebrew'] else 'no'}")
        else:
            print("\n".join(f"{k}={v}" for k, v in plan_tag(args.repo, args.tag).items()))
    except Refused as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
