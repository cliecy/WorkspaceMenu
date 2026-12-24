#!/usr/bin/env python3
"""Check a pull request against the merge bar in AGENTS.md.

Input: the JSON array from `gh api repos/{repo}/pulls/{n}/files` (filename, status, patch).
Output: one JSON object, {"verdict": ..., "reasons": [...]}, where verdict is
  ready    nothing in the rules stops it (CI and the review still have to pass),
  changes  the author has something small to fix,
  owner    the owner must decide (scope, menu bar, protected files on an owner PR),
  blocked  an external PR touches files it must never touch.

A pull request into the 3.0 line (`next`, or a claude/3.0-* branch it is stacked on) has "line": "next" in
the result and slightly different rules, see AGENTS.md "The 3.0 line".

The rules only look at branch names, file names and added CHANGELOG and Info.plist lines, never run PR code.
"""
import argparse
import fnmatch
import json
import os
import re
import sys

PROTECTED = [
    "LICENSE",
    "Vendor/AeroSpace/LICENSE.txt",
    "Vendor/AeroSpace/legal/*",
    ".github/workflows/*",
    "scripts/package.sh",
    "scripts/sign-package.sh",
    "scripts/local-signing.sh",
    "scripts/release.sh",
    # The review and release automation: a PR must not rewrite the rules it is checked by.
    ".github/*",
    "scripts/pr_gate.py",
    "scripts/pr_report.py",
    "scripts/prepare_release.py",
]
# Protected in pull requests into the 3.0 line as well: files main does not have before 3.0. Move them into
# PROTECTED when `next` is merged into it.
NEXT_PROTECTED = ["Vendor/Defi/LICENSE", "scripts/release_plan.py", "scripts/cask.py"]
# On the 3.0 line only the integrator edits these. Everyone else puts their lines into the PR description.
INTEGRATOR_FILES = ["Vendor/AeroSpace/UPSTREAM.md", "CHANGELOG.md", "CHANGELOG-3.0.md"]
# The integrator's pull requests into `next`: the collected 3.0 work, and main's fixes.
INTEGRATOR_HEADS = re.compile(r"(main|claude/3\.0-(integration|sync)(-.+)?)")
# The strip and the panel: AGENTS.md "Menu bar budget" asks the owner first.
MENU_BAR = [
    "WorkspaceMenu/Menu.swift",
    "WorkspaceMenu/UI/MenuBarStrip.swift",
    "WorkspaceMenu/UI/MenuPanel.swift",
    "WorkspaceMenu/UI/PanelView.swift",
]
# Files users would notice a change in.
USER_VISIBLE = ["WorkspaceMenu/*", "Vendor/AeroSpace/Sources/*", "examples/*"]
JUNK = ["build/*", "*.DS_Store", "*.xcuserstate", "*xcuserdata/*", ".swiftpm/*",
        ".claude/settings.local.json", "*.zip", "*.pyc"]
CJK = re.compile(r"[\u4e00-\u9fff]")


def matches(name, patterns):
    return any(fnmatch.fnmatchcase(name, p) for p in patterns)


def added_bullets(patch):
    return [l[1:].strip() for l in (patch or "").splitlines()
            if l.startswith("+") and not l.startswith("+++") and l[1:].lstrip().startswith("- ")]


def is_next(branch):
    """The 3.0 line: `next` and the branches its pull requests are stacked on. Goes when `next` is deleted."""
    return branch == "next" or branch.startswith("claude/3.0-")


def plist_versions(patch, sign):
    """Version and build number on the lines Info.plist's patch adds ("+") or removes ("-")."""
    return re.findall(r"^\%s\s*<string>(\d+(?:\.\d+\.\d+\S*)?)</string>" % sign, patch or "", re.M)


def major(versions):
    return {v.split(".")[0] for v in versions if "." in v}


def check(files, external, release_pr=False, no_changelog=False, base="main", head=""):
    """`head` is empty for a fork: only branch names in this repository mean anything here."""
    names = [f["filename"] for f in files]
    by_name = {f["filename"]: f for f in files}
    plist = by_name.get("WorkspaceMenu/Info.plist", {}).get("patch")
    to_next = is_next(base)
    blocked, owner, changes = [], [], []

    if to_next and head == "main":
        # A sync of main as it is: every line passed these checks, and the owner where needed, on its way into main.
        return verdict(blocked, owner, changes, to_next)

    if release_pr and to_next:
        changes.append(f"A release PR never goes into {base}: nothing is released from the 3.0 line.")
        return verdict(blocked, owner, changes, to_next)

    if release_pr:
        allowed = {"WorkspaceMenu/Info.plist", "CHANGELOG.md", "README.md", "README.zh-CN.md",
                   "CONTRIBUTING.md", "integrations/README.md", "docs/design/ui-2.md"}
        extra = [n for n in names if n not in allowed]
        if extra:
            owner.append("The release PR changes files a release should not touch: " + ", ".join(extra))
        if major(plist_versions(plist, "+")) != major(plist_versions(plist, "-")):
            owner.append("Starts a new major version. Only the owner decides that.")
        return verdict(blocked, owner, changes)

    if not to_next and is_next(head):
        owner.append(f"Brings the 3.0 line into {base}. Only the owner decides when that happens; "
                     "if this is 3.0 work, change the base branch to next.")

    protected = [n for n in names if matches(n, PROTECTED + (NEXT_PROTECTED if to_next else []))]
    if protected:
        msg = "Touches protected files: " + ", ".join(protected)
        (blocked if external else owner).append(msg)

    menu = [n for n in names if n in MENU_BAR]
    if menu:
        owner.append("Changes the menu bar strip or panel (" + ", ".join(menu)
                     + "). AGENTS.md asks the owner before merging these. Put before/after screenshots from "
                     "`bash scripts/render-panel.sh --base origin/main` in the PR description, as for any change "
                     "to what the strip or panel draws.")

    integrator = to_next and INTEGRATOR_HEADS.fullmatch(head)
    if "WorkspaceMenu/Info.plist" in names:
        if to_next and not integrator and plist_versions(plist, "+") != plist_versions(plist, "-"):
            changes.append("Leave the version and build number in Info.plist alone: next never changes them, "
                           "so merging it into main cannot publish anything.")
        else:
            owner.append("Changes Info.plist. Versions are bumped only by the release PR.")

    junk = [n for n in names if matches(n, JUNK)]
    if junk:
        changes.append("Remove generated or local files: " + ", ".join(junk))

    if to_next and not integrator:
        # Many pull requests into next are open at once; these files would conflict in every one of them.
        shared = [n for n in names if n in INTEGRATOR_FILES]
        if shared:
            changes.append("Only the integrator edits " + ", ".join(shared) + " on the 3.0 line. "
                           "Put your lines for them into the PR description instead.")
    else:
        engine = [n for n in names if n.startswith("Vendor/AeroSpace/") and n != "Vendor/AeroSpace/UPSTREAM.md"]
        if engine and "Vendor/AeroSpace/UPSTREAM.md" not in names:
            changes.append("Engine changes need a matching line in Vendor/AeroSpace/UPSTREAM.md.")

    # A maintainer's `no-changelog` label says users cannot notice the change. Only the CHANGELOG rule is skipped.
    # The 3.0 line collects its notes in CHANGELOG-3.0.md, which the integrator writes.
    if not to_next and not no_changelog and any(matches(n, USER_VISIBLE) for n in names):
        bullets = added_bullets(by_name.get("CHANGELOG.md", {}).get("patch"))
        has_zh = any(CJK.search(b) for b in bullets)
        has_en = any(not CJK.search(b) for b in bullets)
        if not (has_zh and has_en):
            changes.append("Add one line to both Unreleased sections of CHANGELOG.md "
                           "(English and 简体中文), unless users cannot notice the change.")

    if ("README.md" in names) != ("README.zh-CN.md" in names):
        changes.append("README.md and README.zh-CN.md must change together.")

    return verdict(blocked, owner, changes, to_next)


def verdict(blocked, owner, changes, to_next=False):
    name = next((n for n, reasons in (("blocked", blocked), ("owner", owner), ("changes", changes)) if reasons), "ready")
    result = {"verdict": name, "reasons": blocked + owner + changes}
    if to_next:
        result["line"] = "next"
    return result


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("files", help="JSON file from the pulls/{n}/files API, or - for stdin")
    p.add_argument("--external", action="store_true", help="the author is not the owner")
    p.add_argument("--release-pr", action="store_true", help="the PR is the bot's release PR")
    # The runner sets GITHUB_BASE_REF; pr-review.yml sets the others. A fork's branch names mean nothing here.
    env = os.environ
    own = env.get("REPO") and env.get("HEAD_REPO") == env.get("REPO")
    p.add_argument("--base", default=env.get("GITHUB_BASE_REF") or "main", help="the branch the PR goes into")
    p.add_argument("--head", default=env.get("HEAD_REF", "") if own else "", help="the PR's branch, not for a fork")
    p.add_argument("--no-changelog", action="store_true",
                   help="a maintainer labelled the PR no-changelog: users cannot notice the change")
    args = p.parse_args(argv)
    text = sys.stdin.read() if args.files == "-" else open(args.files, encoding="utf-8").read()
    data = json.loads(text)
    # `gh api --paginate --slurp` gives a list of pages.
    if data and isinstance(data[0], list):
        data = [f for page in data for f in page]
    result = check(data, args.external, args.release_pr, args.no_changelog, args.base, args.head)
    print(json.dumps(result, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
