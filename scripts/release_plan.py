#!/usr/bin/env python3
"""Decide what a release is, where it comes from and how it is published. AGENTS.md "Two lines" has the rules.

  find          for the Release workflow: the release commits that wait for publishing, as one JSON list
  tag TAG       for scripts/release.sh: commit, branch, CI artifact and ZIP name of vX.Y.Z or vX.Y.Z-beta.N, and what
                is there already: its tag, and a draft or a published release
  state TAG     published, draft or none
  marks TAG     the flags `gh release edit` publishes TAG with, and whether Homebrew gets it

It only reads: git, and GitHub through `gh`. It never tags, uploads, publishes or changes a file.
"""
import argparse
import json
import re
import subprocess
import sys
import tempfile
import time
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
    (scripts/release.sh --promote): only then do the update checker of 2.x and Homebrew offer it. A beta is never a
    promotion, even if it lost its mark on GitHub.

    The Latest mark is all that copies up to 2.1.0 look at, on every Mac. So the newest 2.x always takes it, also from
    a 3.x that GitHub or a person gave it to, and a 3.x never does; only --promote --latest moves it there.
    A version that is not the newest of its line gets neither Latest nor a tap PR."""
    mine = parse(version)
    line = [v for v in finished(releases) if (v[0] >= 3) == (mine[0] >= 3)]
    latest = next((r["tagName"] for r in releases if r["isLatest"]), "no release")
    stays = f"Latest stays on {latest}."
    if mine[3] or (mine[0] >= 3 and not line):
        return {"flags": "--prerelease --latest=false", "homebrew": False, "note": stays}
    newest = all(v <= mine[:3] for v in line)
    if mine[0] >= 3:
        return {"flags": "--prerelease=false --latest=false", "homebrew": newest, "note": stays}
    if not newest:
        return {"flags": "--latest=false", "homebrew": False, "note": f"{stays} {version} is not the newest 2.x."}
    return {"flags": "--latest", "homebrew": True, "note": f"Latest moves from {latest} to v{version}."}


def finished(releases):
    """(major, minor, patch) of every published release that is neither a pre-release nor a beta."""
    tags = [r["tagName"] for r in releases if not r["isDraft"] and not r["isPrerelease"]]
    return [stable(t) for t in tags if stable(t)]


def stable(tag):
    """(major, minor, patch) of a tag like v3.0.0, or None for anything else, a beta included."""
    m = VERSION.fullmatch(tag[1:]) if tag.startswith("v") else None
    return parse(tag[1:])[:3] if m and not m[4] else None


def state(tag, releases):
    """"published", "draft" or "none"."""
    drafts = [r["isDraft"] for r in releases if r["tagName"] == tag]
    return "none" if not drafts else "draft" if all(drafts) else "published"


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


def tags():
    """{tag: commit} on GitHub. A clone can still have a tag that was deleted there."""
    found = {}
    for line in out("git", "ls-remote", "--tags", "origin").splitlines():
        sha, name = line.split("\t")
        found[name.removeprefix("refs/tags/").removesuffix("^{}")] = sha  # x^{} follows x: the commit of an annotated tag
    return found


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
        subprocess.run(["tar", "-x", "-C", folder], input=data.stdout, check=True)
        out(sys.executable, "-B", str(Path(folder) / "scripts/prepare_release.py"), "--root", folder, "notes", version)


def ci_run(repo, sha):
    """(id, status, conclusion) of the CI run for the push of `sha` to a branch, or None. A run for a tag on the same
    commit does not count: for a beta it built another version."""
    line = out("gh", "run", "list", "-R", repo, "--workflow", "ci.yml", "--commit", sha, "--event", "push", "--limit", "20",
               "--json", "databaseId,status,conclusion,headBranch",
               "--jq", '[.[] | select(.headBranch | test("^v[0-9]") | not)][0] // empty | "\\(.databaseId) \\(.status) \\(.conclusion)"')
    return tuple((line + " ").split(" ")[:3]) if line else None


def waiting(repo, branch, by_hand, published):
    """The release of `branch` that CI has passed and that is not published, or None."""
    sha = release_commit(branch)
    version, minimum = plist_at(sha)
    tag = f"v{version}"
    there, tagged = state(tag, published), tags().get(tag)
    if there == "published":
        print(f"{branch}: {tag} is already published. Nothing to release.", file=sys.stderr)
        return None
    if tagged:
        # The draft is made before the tag, so a try that failed leaves both. A tag alone means that somebody deleted
        # the release, and the next push must not bring it back.
        if there == "none" and not by_hand:
            print(f"::notice::{branch}: {tag} has a tag but no release, so it was withdrawn. "
                  "Run this workflow by hand to publish it again.", file=sys.stderr)
            return None
        if tagged != sha:
            raise Refused(f"{branch}: {tag} is on {tagged}, not on the release commit {sha}.")
    if parse(version)[3]:
        raise Refused(f"{branch}: Info.plist says {version}. A beta is tagged with scripts/release.sh, never merged.")
    if branch == LINE_2X and parse(version)[0] > 2:
        raise Refused(f"{branch}: {version} does not belong on this branch.")
    artifact, zip_name = package(version, minimum)
    check_notes(sha, version)
    run = ci_run(repo, sha)
    age = time.time() - int(out("git", "show", "-s", "--format=%ct", sha))
    if run is None and (by_hand or age > 15 * 60):
        # Waiting would never end. On release/2.x this is what a missing line in its ci.yml looks like.
        raise Refused(f"No CI run for the release commit {sha}. Does ci.yml on {branch} run for pushes to {branch}?")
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
    published = releases(repo)
    for branch in ("main", LINE_2X):
        if not branch_exists(branch):
            continue
        try:
            release = waiting(repo, branch, by_hand, published)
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
    there = tags()
    exists = tag in there
    if exists:
        out("git", "fetch", "--quiet", "--force", "origin", f"refs/tags/{tag}:refs/tags/{tag}")
        sha = out("git", "rev-parse", f"{tag}^{{commit}}")
        if out("git", "merge-base", "--is-ancestor", sha, f"origin/{branch}", check=False) is None:
            raise Refused(f"{tag} is not on {branch}.")
    else:
        sha = out("git", "rev-parse", f"origin/{branch}") if beta else release_commit(branch)
    built, minimum = plist_at(sha)
    if beta:
        newest = max((v for v in map(stable, there) if v and v[0] >= 3), default=None)
        if newest:
            name = "v%d.%d.%d" % newest
            if newest >= (major, minor, patch):
                raise Refused(f"{name} is already out. The next beta is for a later version.")
            if out("git", "merge-base", "--is-ancestor", there[name], sha, check=False) is None:
                raise Refused(f"{branch} does not have {name} yet, so this beta would be older. Merge main into {branch} first.")
    elif built != version:
        raise Refused(f'{branch} is at {built}, not {version}. Merge the "Release {version}" PR first.')
    artifact, zip_name = package(version, minimum)
    if not exists:
        check_notes(sha, version)
        run = ci_run(repo, sha)
        if run is None or run[1:] != ("completed", "success"):
            how = "not started" if run is None else run[2] or run[1]
            raise Refused(f"CI on {sha} ({branch}) has not passed ({how}). Try again when it is green.")
    return {"version": version, "sha": sha, "branch": branch, "exists": "yes" if exists else "no",
            "state": state(tag, releases(repo)),
            "beta": "yes" if beta else "no", "artifact": artifact, "zip": zip_name}


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--repo", default=REPO)
    sub = p.add_subparsers(dest="cmd", required=True)
    f = sub.add_parser("find")
    f.add_argument("--by-hand", action="store_true", help="a missing CI run is an error, not a reason to wait")
    for name in ("tag", "state", "marks"):
        sub.add_parser(name).add_argument("tag")
    args = p.parse_args(argv)
    try:
        if args.cmd == "find":
            found, errors = find(args.repo, args.by_hand)
            print("releases=" + json.dumps(found))
            for error in errors:
                print(f"::error::{error}", file=sys.stderr)
            return 1 if errors and not found else 0
        if args.cmd == "state":
            print(state(args.tag, releases(args.repo)))
        elif args.cmd == "marks":
            how = marks(args.tag.removeprefix("v"), releases(args.repo))
            print(f"flags={how['flags']}\nhomebrew={'yes' if how['homebrew'] else 'no'}\nnote={how['note']}")
        else:
            print("\n".join(f"{k}={v}" for k, v in plan_tag(args.repo, args.tag).items()))
    except Refused as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
