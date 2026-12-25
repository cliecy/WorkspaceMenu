"""The PR gate and the release preparation follow AGENTS.md."""
from pathlib import Path
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

project = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(project / "scripts"))
import pr_gate  # noqa: E402
import pr_report  # noqa: E402
import prepare_release  # noqa: E402
import test_workflows as workflow  # noqa: E402


def f(name, patch=""):
    return {"filename": name, "status": "modified", "patch": patch}


def plist(old, new, build=("26", "27")):
    """A patch of Info.plist that changes the version, and the build number if it is given."""
    lines = [f"-\t<string>{old}</string>", f"+\t<string>{new}</string>", " \t<key>CFBundleVersion</key>"]
    if build:
        lines += [f"-\t<string>{build[0]}</string>", f"+\t<string>{build[1]}</string>"]
    return f("WorkspaceMenu/Info.plist", "@@ -22,7 +22,7 @@\n \t<key>CFBundleShortVersionString</key>\n"
             + "\n".join(lines))


MINIMUM_ONLY = f("WorkspaceMenu/Info.plist", "@@ -24,5 +24,5 @@\n \t<string>26</string>\n"
                 " \t<key>LSMinimumSystemVersion</key>\n-\t<string>14.0</string>\n+\t<string>15.4</string>\n")
ENGINE = f("Vendor/AeroSpace/Sources/AppBundle/x.swift")
UPSTREAM = f("Vendor/AeroSpace/UPSTREAM.md")
CHANGELOG_BOTH = f("CHANGELOG.md", "@@ -7,2 +7,3 @@\n ### Unreleased\n+- Fix the strip.\n@@ -78 +79,2 @@\n+- 修复菜单栏。\n")


class Gate(unittest.TestCase):
    def verdict(self, files, external=True, release_pr=False):
        return pr_gate.check(files, external, release_pr)["verdict"]

    def test_docs_only_is_ready(self):
        self.assertEqual(self.verdict([f("docs/manual.md")]), "ready")

    def test_user_visible_change_needs_both_changelog_lines(self):
        self.assertEqual(self.verdict([f("WorkspaceMenu/Snap.swift")]), "changes")
        en_only = f("CHANGELOG.md", "+- Fix the strip.\n")
        self.assertEqual(self.verdict([f("WorkspaceMenu/Snap.swift"), en_only]), "changes")
        self.assertEqual(self.verdict([f("WorkspaceMenu/Snap.swift"), CHANGELOG_BOTH]), "ready")

    def test_no_changelog_label_skips_only_the_changelog_rule(self):
        code = [f("WorkspaceMenu/Snap.swift")]
        self.assertEqual(pr_gate.check(code, False, no_changelog=True)["verdict"], "ready")
        engine = [f("Vendor/AeroSpace/Sources/AppBundle/x.swift")]
        self.assertEqual(pr_gate.check(engine, False, no_changelog=True)["verdict"], "changes")
        menu = [f("WorkspaceMenu/UI/MenuBarStrip.swift")]
        self.assertEqual(pr_gate.check(menu, False, no_changelog=True)["verdict"], "owner")
        self.assertEqual(pr_gate.check([f("LICENSE")], True, no_changelog=True)["verdict"], "blocked")
        self.assertEqual(pr_gate.check([f("README.md")], False, no_changelog=True)["verdict"], "changes")

    def test_menu_bar_change_asks_for_screenshots(self):
        reasons = pr_gate.check([f("WorkspaceMenu/UI/PanelView.swift")], False, no_changelog=True)["reasons"]
        self.assertTrue(any("scripts/render-panel.sh" in r for r in reasons), reasons)

    def test_protected_files(self):
        for name in ["LICENSE", ".github/workflows/ci.yml", "scripts/sign-package.sh",
                     "Vendor/AeroSpace/legal/third-party-license/x.txt"]:
            self.assertEqual(self.verdict([f(name)], external=True), "blocked", name)
            self.assertEqual(self.verdict([f(name)], external=False), "owner", name)

    def test_menu_bar_asks_owner(self):
        files = [f("WorkspaceMenu/UI/MenuBarStrip.swift"), CHANGELOG_BOTH]
        self.assertEqual(self.verdict(files, external=False), "owner")

    def test_engine_needs_upstream_note(self):
        files = [f("Vendor/AeroSpace/Sources/AppBundle/x.swift"), CHANGELOG_BOTH]
        self.assertEqual(self.verdict(files), "changes")
        self.assertEqual(self.verdict(files + [f("Vendor/AeroSpace/UPSTREAM.md")]), "ready")

    def test_readmes_change_together(self):
        self.assertEqual(self.verdict([f("README.md")]), "changes")
        self.assertEqual(self.verdict([f("README.md"), f("README.zh-CN.md")]), "ready")

    def test_junk_and_version(self):
        self.assertEqual(self.verdict([f("build/WorkspaceMenu.app/x")]), "changes")
        self.assertEqual(self.verdict([f("WorkspaceMenu/Info.plist"), CHANGELOG_BOTH]), "owner")

    def test_release_pr(self):
        ok = [f("WorkspaceMenu/Info.plist"), f("CHANGELOG.md"), f("README.md"), f("README.zh-CN.md")]
        self.assertEqual(self.verdict(ok, external=False, release_pr=True), "ready")
        self.assertEqual(self.verdict(ok + [f("WorkspaceMenu/Snap.swift")], False, True), "owner")

    def test_only_the_owner_starts_a_major_version(self):
        for old, new, want in [("2.1.0", "2.1.1", "ready"), ("2.1.0", "2.2.0", "ready"), ("2.9.3", "3.0.0", "owner")]:
            got = pr_gate.check([plist(old, new), f("CHANGELOG.md")], False, release_pr=True)
            self.assertEqual(got["verdict"], want, new)
            self.assertEqual(pr_report.final_verdict(got, owner_approved=True), "ready")


class GateForNext(unittest.TestCase):
    """Pull requests into the 3.0 line. Everything else keeps main's rules."""

    def check(self, files, base="next", head="claude/3.0-focus", external=False, **more):
        return pr_gate.check(files, external, base=base, head=head, **more)

    def verdict(self, *args, **more):
        return self.check(*args, **more)["verdict"]

    def test_no_2x_changelog_and_no_upstream_line(self):
        code = [f("WorkspaceMenu/Snap.swift"), ENGINE]
        for base in ["next", "claude/3.0-base"]:
            self.assertEqual(self.verdict(code, base=base), "ready", base)
        for base in ["main", "release/2.x"]:
            got = self.check(code, base=base, head="claude/fix")
            self.assertEqual((got["verdict"], len(got["reasons"])), ("changes", 2), base)

    def test_only_the_integrator_edits_the_shared_files(self):
        for name in ["Vendor/AeroSpace/UPSTREAM.md", "CHANGELOG.md", "CHANGELOG-3.0.md"]:
            self.assertEqual(self.verdict([f(name)]), "changes", name)
            for head in ["claude/3.0-integration", "claude/3.0-sync-2.1.1", "main"]:
                self.assertEqual(self.verdict([f(name)], head=head), "ready", (name, head))
        # A fork's branch name is not passed on, so it cannot call itself the integrator.
        self.assertEqual(self.verdict([UPSTREAM], head="", external=True), "changes")

    def test_the_integrator_records_engine_changes(self):
        self.assertEqual(self.verdict([ENGINE], head="claude/3.0-integration"), "changes")
        self.assertEqual(self.verdict([ENGINE, UPSTREAM], head="claude/3.0-integration"), "ready")

    def test_protected_files_and_menu_bar_still_ask_the_owner(self):
        names = ["LICENSE", ".github/workflows/ci.yml", "scripts/release.sh", "Vendor/Defi/LICENSE",
                 "scripts/release_plan.py", "WorkspaceMenu/UI/PanelView.swift"]
        for name in names:
            for head in ["claude/3.0-focus", "claude/3.0-integration"]:
                self.assertEqual(self.verdict([f(name)], head=head), "owner", (name, head))
        for name in names[:-1]:
            self.assertEqual(self.verdict([f(name)], head="", external=True), "blocked", name)

    def test_a_plain_sync_of_main_needs_no_second_approval(self):
        release = [plist("2.1.0", "2.1.1"), f("CHANGELOG.md"), f(".github/workflows/ci.yml"), ENGINE, UPSTREAM]
        self.assertEqual(self.verdict(release, head="main"), "ready")
        # With conflicts resolved on a branch the content is no longer just main's.
        self.assertEqual(self.verdict(release, head="claude/3.0-sync-2.1.1"), "owner")

    def test_next_never_changes_the_version(self):
        self.assertEqual(self.verdict([MINIMUM_ONLY]), "owner")
        for patch in [plist("2.1.0", "3.0.0"), plist("2.1.0", "3.0.0-beta.1", build=None)]:
            got = self.check([patch])
            self.assertEqual(got["verdict"], "changes")
            self.assertIn("next never changes them", got["reasons"][0])
            self.assertEqual(pr_report.final_verdict(got, owner_approved=True), "changes")

    def test_no_release_pr_into_next(self):
        got = self.check([plist("2.1.0", "2.1.1"), f("CHANGELOG.md")], head="claude/release-2.1.1", release_pr=True)
        self.assertEqual(got["verdict"], "changes")

    def test_3_0_work_reaches_main_only_through_the_owner(self):
        for head in ["next", "claude/3.0-focus"]:
            for base in ["main", "release/2.x"]:
                got = self.check([f("docs/manual.md")], base=base, head=head)
                self.assertEqual(got["verdict"], "owner", (head, base))
                self.assertNotIn("line", got)

    def test_ready_for_next_is_not_ready_to_merge(self):
        ready = self.check([f("WorkspaceMenu/Snap.swift")])
        self.assertEqual(pr_report.final_verdict(ready), "next")
        owner = self.check([MINIMUM_ONLY])
        self.assertEqual(pr_report.final_verdict(owner), "owner")
        self.assertEqual(pr_report.final_verdict(owner, owner_approved=True), "next")
        text = pr_report.body("next", owner["reasons"], owner_approved=True)
        self.assertIn("real merge commit", text)
        self.assertIn("hourly maintainer leaves it alone", text)
        self.assertIn("The owner accepted", text)

    def test_release_files_of_3_0_are_protected_on_every_branch(self):
        """`next` brings them to main; from then on they decide what gets signed there."""
        for name in ("scripts/release_plan.py", "scripts/cask.py", "scripts/tap.sh", "Vendor/Defi/LICENSE"):
            for base in ("main", "release/2.x", "next"):
                got = self.check([f(name)], base=base, head="", external=True)
                self.assertEqual(got["verdict"], "blocked", (name, base))

    def test_the_list_of_protected_files(self):
        self.assertEqual(pr_gate.PROTECTED, [
            "LICENSE", "Vendor/AeroSpace/LICENSE.txt", "Vendor/AeroSpace/legal/*", ".github/workflows/*",
            "scripts/package.sh", "scripts/sign-package.sh", "scripts/local-signing.sh", "scripts/release.sh",
            ".github/*", "scripts/pr_gate.py", "scripts/pr_report.py", "scripts/prepare_release.py",
            "Vendor/Defi/LICENSE", "scripts/release_plan.py", "scripts/cask.py", "scripts/tap.sh"])


@unittest.skipUnless(workflow.modern_bash(), "the runner's shell is bash 4 or later")
class GateWorkflow(unittest.TestCase):
    """The step in pr-review.yml, run with a stand-in for gh: which label a pull request ends up with."""
    script = workflow.step(project / ".github/workflows/pr-review.yml", "Check the merge bar, label and comment")

    def run_checks(self, files, base, head, repo="cliecy/WorkspaceMenu", author="cliecy", labels=(),
                   action="opened", old_base="", script=script):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        (tmp / "files.in").write_text(json.dumps([files]), encoding="utf-8")
        (tmp / "labels").write_text("".join(l + "\n" for l in labels), encoding="utf-8")
        workflow.tool(tmp, "gh", f"""
            echo "$*" >> "{tmp}/log"
            case "$*" in
              *"-X DELETE"*labels/owner-approved*) sed -i.bak /^owner-approved$/d "{tmp}/labels" ;;
              *pulls/7/files*) cat "{tmp}/files.in" ;;
              *issues/7/labels\\ --jq*) cat "{tmp}/labels" ;;
            esac
            """)
        done = workflow.run(script, project, {
            "PATH": f"{tmp}:{os.environ['PATH']}", "RUNNER_TEMP": tmp, "REPO": "cliecy/WorkspaceMenu", "PR": 7,
            "AUTHOR": author, "HEAD_REPO": repo, "HEAD_REF": head, "GITHUB_BASE_REF": base, "OLD_BASE": old_base,
            "ACTION": action, "ATTEMPT": 1}, bash=workflow.modern_bash())
        set_label = [l.split("labels[]=")[1] for l in (tmp / "log").read_text().splitlines() if "labels[]=" in l]
        self.assertLessEqual(len(set_label), 1, done.stdout + done.stderr)
        return set_label[0] if set_label else None, done.returncode

    def test_labels(self):
        code = [f("WorkspaceMenu/Snap.swift")]
        for files, base, head, more, want in [
            (code, "main", "claude/fix", {}, ("needs-changes", 1)),
            (code + [CHANGELOG_BOTH], "main", "claude/fix", {}, ("ready-to-merge", 0)),
            (code, "next", "claude/3.0-focus", {}, ("ready-for-next", 0)),
            (code, "claude/3.0-base", "claude/3.0-focus", {}, ("ready-for-next", 0)),
            (code + [CHANGELOG_BOTH], "main", "claude/3.0-focus", {}, ("needs-owner", 1)),
            ([MINIMUM_ONLY], "next", "claude/3.0-base", {}, ("needs-owner", 1)),
            ([MINIMUM_ONLY], "next", "claude/3.0-base", {"labels": ["owner-approved"]}, ("ready-for-next", 0)),
            ([plist("2.1.0", "2.1.1")], "main", "claude/release-2.1.1", {}, ("ready-to-merge", 0)),
            ([plist("2.1.0", "3.0.0")], "main", "claude/release-3.0.0", {}, ("needs-owner", 1)),
            # A fork cannot borrow a branch name's rights.
            ([UPSTREAM], "next", "claude/3.0-integration", {"repo": "x/WorkspaceMenu", "author": "x"},
             ("needs-changes", 1)),
            ([plist("2.1.0", "2.1.1")], "main", "claude/release-2.1.1", {"repo": "x/WorkspaceMenu", "author": "x"},
             ("needs-owner", 1)),
        ]:
            self.assertEqual(self.run_checks(files, base, head, **more), want, (base, head, more))

    def test_an_older_copy_of_the_workflow(self):
        """next keeps its old copy until main is synced into it, and that copy does not know the label. Its pull
        requests then stay red without a label: never ready-to-merge."""
        old = self.script.replace(" [next]=ready-for-next", "").replace(" [next]=c2e0c6", "")
        old = old.replace(' || [ "$final" = next ]', "")
        self.assertEqual(old.count("next"), 0)
        code = [f("WorkspaceMenu/Snap.swift")]
        self.assertEqual(self.run_checks(code, "next", "claude/3.0-focus", script=old), (None, 1))
        self.assertEqual(self.run_checks(code + [CHANGELOG_BOTH], "main", "claude/fix", script=old),
                         ("ready-to-merge", 0))

    def test_another_base_needs_a_new_owner_decision(self):
        approved = {"labels": ["owner-approved"]}
        docs = [f("docs/manual.md")]
        args = (docs, "main", "claude/3.0-focus")
        self.assertEqual(self.run_checks(*args, action="edited", **approved), ("ready-to-merge", 0))
        self.assertEqual(self.run_checks(*args, action="edited", old_base="next", **approved), ("needs-owner", 1))
        self.assertEqual(self.run_checks(*args, action="synchronize", **approved), ("needs-owner", 1))


class Report(unittest.TestCase):
    def test_owner_approval_only_overrides_owner(self):
        self.assertEqual(pr_report.final_verdict({"verdict": "owner"}, owner_approved=True), "ready")
        self.assertEqual(pr_report.final_verdict({"verdict": "owner"}), "owner")
        self.assertEqual(pr_report.final_verdict({"verdict": "changes"}, owner_approved=True), "changes")
        self.assertEqual(pr_report.final_verdict({"verdict": "blocked"}, owner_approved=True), "blocked")

    def test_body_has_marker_reasons_and_footer(self):
        text = pr_report.body("changes", ["Add a CHANGELOG line."])
        self.assertTrue(text.startswith(pr_report.MARKER))
        self.assertIn("- Add a CHANGELOG line.", text)
        self.assertIn("Generated by [Claude Code]", text)


class Release(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        for rel in ["CHANGELOG.md", prepare_release.PLIST, *prepare_release.VERSION_FILES]:
            (self.root / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(project / rel, self.root / rel)
        # Start from empty Unreleased sections, whatever the real CHANGELOG holds today.
        path = self.root / "CHANGELOG.md"
        text = path.read_text(encoding="utf-8")
        for head in (prepare_release.EN_HEAD, prepare_release.ZH_HEAD):
            a, b = prepare_release.section(text, head)
            text = text[:a] + "\n" + text[b:]
        path.write_text(text, encoding="utf-8")
        # Until 3.0.0 is out, `next` has a 2.x version with the minimum of 3.0. That state cannot be released
        # (tests/test_release_lines.py); these tests are about a line that can.
        plist = self.root / prepare_release.PLIST
        text = plist.read_text(encoding="utf-8")
        if prepare_release.plist_value(text, "CFBundleShortVersionString").startswith("2."):
            plist.write_text(prepare_release.set_plist_value(text, "LSMinimumSystemVersion", "14.0"), encoding="utf-8")
        self.version = prepare_release.plist_value(
            (project / prepare_release.PLIST).read_text(encoding="utf-8"), "CFBundleShortVersionString")

    def add_entries(self):
        path = self.root / "CHANGELOG.md"
        text = path.read_text(encoding="utf-8")
        text = text.replace("### Unreleased\n", "### Unreleased\n\n- Fix a thing.\n", 1)
        text = text.replace("### 未发布\n", "### 未发布\n\n- 修复一个问题。\n", 1)
        path.write_text(text, encoding="utf-8")

    def test_next_version(self):
        self.assertEqual(prepare_release.next_version("1.3.2", "patch"), "1.3.3")
        self.assertEqual(prepare_release.next_version("1.3.2", "minor"), "1.4.0")
        self.assertEqual(prepare_release.next_version("1.3.2", "major"), "2.0.0")
        with self.assertRaises(SystemExit):
            prepare_release.next_version("1.3.2", "huge")

    def test_prepare_moves_entries_and_bumps(self):
        self.add_entries()
        self.assertEqual(prepare_release.pending(self.root), 2)
        new = prepare_release.prepare(self.root, "patch")
        self.assertEqual(new, prepare_release.next_version(self.version, "patch"))
        self.assertEqual(prepare_release.pending(self.root), 0)
        en, zh = prepare_release.version_section((self.root / "CHANGELOG.md").read_text(encoding="utf-8"), new)
        self.assertEqual((en, zh), ("- Fix a thing.", "- 修复一个问题。"))
        plist = (self.root / prepare_release.PLIST).read_text(encoding="utf-8")
        self.assertEqual(prepare_release.plist_value(plist, "CFBundleShortVersionString"), new)
        for rel in prepare_release.VERSION_FILES:
            text = (self.root / rel).read_text(encoding="utf-8")
            # The READMEs are posters and show no version; every other file must show the new one.
            (self.assertNotIn if rel.startswith("README") else self.assertIn)(new, text, rel)
            self.assertNotIn(self.version, text, rel)
        notes = prepare_release.notes(self.root, new)
        self.assertIn(f"{prepare_release.package(new, prepare_release.plist_value(plist, 'LSMinimumSystemVersion'))[1]}.sha256",
                      notes)
        self.assertIn("not notarized", notes)
        self.assertIn("未经 Apple 公证", notes)

    def test_prepare_refuses_empty(self):
        with self.assertRaises(SystemExit):
            prepare_release.prepare(self.root, "patch")

    def test_plist_stays_valid(self):
        if not shutil.which("plutil"):
            self.skipTest("plutil is macOS only")
        self.add_entries()
        prepare_release.prepare(self.root, "minor")
        subprocess.run(["plutil", "-lint", str(self.root / prepare_release.PLIST)], check=True)


if __name__ == "__main__":
    unittest.main()
