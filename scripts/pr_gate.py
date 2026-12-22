#!/usr/bin/env python3
"""Check a pull request against the merge bar in AGENTS.md.

Input: the JSON array from `gh api repos/{repo}/pulls/{n}/files` (filename, status, patch).
Output: one JSON object, {"verdict": ..., "reasons": [...]}, where verdict is
  ready    nothing in the rules stops it (CI and the review still have to pass),
  changes  the author has something small to fix,
  owner    the owner must decide (scope, menu bar, protected files on an owner PR),
  blocked  an external PR touches files it must never touch.

The rules only look at file names and added CHANGELOG lines, never run PR code.
"""
import argparse
import fnmatch
import json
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


def check(files, external, release_pr=False, no_changelog=False):
    names = [f["filename"] for f in files]
    by_name = {f["filename"]: f for f in files}
    blocked, owner, changes = [], [], []

    if release_pr:
        allowed = {"WorkspaceMenu/Info.plist", "CHANGELOG.md", "README.md", "README.zh-CN.md",
                   "CONTRIBUTING.md", "integrations/README.md", "docs/design/ui-2.md"}
        extra = [n for n in names if n not in allowed]
        if extra:
            owner.append("The release PR changes files a release should not touch: " + ", ".join(extra))
        return verdict(blocked, owner, changes)

    protected = [n for n in names if matches(n, PROTECTED)]
    if protected:
        msg = "Touches protected files: " + ", ".join(protected)
        (blocked if external else owner).append(msg)

    menu = [n for n in names if n in MENU_BAR]
    if menu:
        owner.append("Changes the menu bar strip or panel (" + ", ".join(menu)
                     + "). AGENTS.md asks the owner before merging these. Put before/after screenshots from "
                     "`bash scripts/render-panel.sh --base origin/main` in the PR description, as for any change "
                     "to what the strip or panel draws.")

    if "WorkspaceMenu/Info.plist" in names:
        owner.append("Changes Info.plist. Versions are bumped only by the release PR.")

    junk = [n for n in names if matches(n, JUNK)]
    if junk:
        changes.append("Remove generated or local files: " + ", ".join(junk))

    engine = [n for n in names if n.startswith("Vendor/AeroSpace/") and n != "Vendor/AeroSpace/UPSTREAM.md"]
    if engine and "Vendor/AeroSpace/UPSTREAM.md" not in names:
        changes.append("Engine changes need a matching line in Vendor/AeroSpace/UPSTREAM.md.")

    # A maintainer's `no-changelog` label says users cannot notice the change. Only the CHANGELOG rule is skipped.
    if not no_changelog and any(matches(n, USER_VISIBLE) for n in names):
        bullets = added_bullets(by_name.get("CHANGELOG.md", {}).get("patch"))
        has_zh = any(CJK.search(b) for b in bullets)
        has_en = any(not CJK.search(b) for b in bullets)
        if not (has_zh and has_en):
            changes.append("Add one line to both Unreleased sections of CHANGELOG.md "
                           "(English and 简体中文), unless users cannot notice the change.")

    if ("README.md" in names) != ("README.zh-CN.md" in names):
        changes.append("README.md and README.zh-CN.md must change together.")

    return verdict(blocked, owner, changes)


def verdict(blocked, owner, changes):
    for name, reasons in (("blocked", blocked), ("owner", owner), ("changes", changes)):
        if reasons:
            return {"verdict": name, "reasons": blocked + owner + changes}
    return {"verdict": "ready", "reasons": []}


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("files", help="JSON file from the pulls/{n}/files API, or - for stdin")
    p.add_argument("--external", action="store_true", help="the author is not the owner")
    p.add_argument("--release-pr", action="store_true", help="the PR is the bot's release PR")
    p.add_argument("--no-changelog", action="store_true",
                   help="a maintainer labelled the PR no-changelog: users cannot notice the change")
    args = p.parse_args(argv)
    text = sys.stdin.read() if args.files == "-" else open(args.files, encoding="utf-8").read()
    data = json.loads(text)
    # `gh api --paginate --slurp` gives a list of pages.
    if data and isinstance(data[0], list):
        data = [f for page in data for f in page]
    print(json.dumps(check(data, args.external, args.release_pr, args.no_changelog), ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
