"""A release that fails half way must go out with the next try, whoever makes it, on both lines.

The real steps of release.yml and the real release.sh run against the stand-in for GitHub of test_release_lines.py,
which can fail at any call. Each test replays one way a release or a promotion went wrong, or could."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import copy
import functools
import re
import shutil
import subprocess
import tempfile
import threading
import unittest

import test_release_lines as lines
import test_workflows as workflow

WORKFLOW_STEP = "Tag, upload and publish"
# Everything that can fail between the signed ZIP and the published release.
CALLS = ["release create", "push the tag", "release upload", "release download", "release edit"]
LOCK = threading.Lock()
ON_MAC = unittest.skipUnless(shutil.which("plutil"), "release.sh needs macOS")

# The workflow publishes 2.1.1 with a ZIP that it signed itself.
OTHER_ZIP = '''
import hashlib, json, os
from pathlib import Path
hub = Path(os.environ["HUB"])
state = json.loads((hub / "state.json").read_text())
for r in state["releases"]:
    r["isLatest"] = r["tagName"] == "v2.1.1"
    r["isDraft"] = False
(hub / "state.json").write_text(json.dumps(state))
folder = hub / "assets/v2.1.1"
folder.mkdir(parents=True, exist_ok=True)
name = "WorkspaceMenu-2.1.1-macOS-universal.zip"
(folder / name).write_text("the workflow's ZIP")
(folder / (name + ".sha256")).write_text(hashlib.sha256(b"the workflow's ZIP").hexdigest() + "  " + name + "\\n")
'''


class Keep:
    """Takes the place of a test for a repository that more than one test copies."""
    cleanups = []

    def addCleanup(self, *call, **options):
        self.cleanups.append((call, options))


def tearDownModule():
    for (call, *args), options in Keep.cleanups:
        call(*args, **options)


def ready(test, line):
    """A copy of merged(line), because making one takes a while."""
    with LOCK:
        source = merged(line)
    hub = copy.deepcopy(source)
    hub.root = Path(tempfile.mkdtemp())
    test.addCleanup(shutil.rmtree, hub.root, ignore_errors=True)
    shutil.copytree(source.root, hub.root, dirs_exist_ok=True)
    hub.clone, hub.bin = hub.root / "clone", hub.root / "bin"
    hub.env.update(HUB=hub.root, PATH=hub.env["PATH"].replace(str(source.bin), str(hub.bin)))
    hub.git("remote", "set-url", "origin", str(hub.root / "origin.git"))
    return hub


@functools.cache
def merged(line):
    """A release PR was merged with green CI: 2.1.1 as today, or 3.0.0 with release/2.x beside it."""
    hub = lines.Hub(Keep())
    if line == 3:
        hub.git("branch", "release/2.x", "main")
        hub.git("push", "-q", "origin", "release/2.x")
        hub.start_next()
        hub.merge_next()
    hub.sha = hub.release_pr("major" if line == 3 else "patch")
    hub.tag = "v3.0.0" if line == 3 else "v2.1.1"
    return hub


def one(hub, **how):
    found, code, text = hub.find(**how)
    if (len(found), code) != (1, 0):
        raise AssertionError(text)
    return found[0]


def cask_on_main(hub):
    return (hub.root / "tap/Casks/workspacemenu.rb").read_text(encoding="utf-8")


def published_sha256(hub, tag):
    path = next((hub.root / "assets" / tag).glob("*.sha256"))
    done = subprocess.run(["shasum", "-a", "256", "-c", path.name], cwd=path.parent, capture_output=True, text=True)
    if done.returncode:
        raise AssertionError(done.stdout + done.stderr)
    return path.read_text(encoding="utf-8").split()[0]


class Case(unittest.TestCase):
    def each(self, cases, check):
        """Every case has its own repository, so they can run side by side."""
        with ThreadPoolExecutor(4) as pool:
            list(pool.map(lambda case: check(*case), cases))

    def assert_out(self, hub, note=""):
        """Published once, on the release commit, with the marks of its line. Homebrew gets the ZIP that people
        download, or nothing if this is a pre-release."""
        hub.load()
        found = [r for r in hub.state["releases"] if r["tagName"] == hub.tag]
        three = hub.tag == "v3.0.0"
        self.assertEqual([(r["isDraft"], r["isPrerelease"], r["isLatest"]) for r in found], [(False, three, not three)], note)
        self.assertIn("- A fix.", found[0]["body"], note)
        self.assertEqual(hub.git("ls-remote", "origin", f"refs/tags/{hub.tag}").split()[0], hub.sha, note)
        sha256 = published_sha256(hub, hub.tag)
        if three:
            self.assertEqual((hub.state["tap_prs"], hub.tap_cask("3.0.0")), ([], None), note)
            self.assertTrue(hub.release("v2.1.0")["isLatest"], note)
        else:
            self.assertEqual(hub.state["tap_prs"], ["workspacemenu-2.1.1"], note)
            self.assertIn(f'version "2.1.1"\n  sha256 "{sha256}"', hub.tap_cask("2.1.1"), note)
        self.assertEqual(hub.find()[:2], ([], 0), note)

    def assert_nothing_public(self, hub, note=""):
        """What a failed try leaves is invisible, and harmless if somebody publishes the draft on the website."""
        for r in hub.load()["releases"]:
            if r["tagName"] == hub.tag:
                self.assertEqual((r["isDraft"], r["isPrerelease"]), (True, hub.tag == "v3.0.0"), note)
        self.assertTrue(hub.release("v2.1.0")["isLatest"], note)
        self.assertEqual(hub.state["tap_prs"], [], note)


class Repeat(Case):
    """publish-1 and publish-2"""
    both = [(line, call) for line in (2, 3) for call in CALLS]
    # On the Mac the lines differ only in the marks and the tap PR.
    most = [(2, call) for call in CALLS] + [(3, "push the tag"), (3, "release edit")]

    def failed(self, line, call):
        hub = ready(self, line)
        entry = one(hub)
        hub.fail_once(call)
        self.assertEqual(hub.publish(entry, fails=True), WORKFLOW_STEP, (line, call))
        self.assert_nothing_public(hub, (line, call))
        return hub

    def test_the_next_push_and_run_workflow_go_on(self):
        def check(line, call):
            hub = self.failed(line, call)
            by_hand = one(hub, by_hand=True)
            hub.write("docs/x.md", "x")
            hub.commit("Docs")
            entry = one(hub)
            self.assertEqual((entry["sha"], by_hand), (hub.sha, entry), (line, call))
            hub.publish(entry)
            self.assert_out(hub, (line, call))

        self.each(self.both, check)

    def test_the_same_job_runs_again(self):
        """Re-run failed jobs. When only the tap calls failed, the release is out and keeps its ZIP."""
        def check(line, call):
            hub = ready(self, line)
            entry = one(hub)
            hub.fail_once(call)
            self.assertIsNotNone(hub.publish(entry, fails=True), (line, call))
            hub.publish(entry)
            self.assert_out(hub, (line, call))
            hub.publish(entry)  # and once more, when everything is done
            self.assert_out(hub, (line, call))

        self.each([*self.both, (2, "push to the tap"), (2, "api")], check)

    @ON_MAC
    def test_release_sh_goes_on_after_the_workflow(self):
        """The tag that the workflow pushed has no CI run. release.sh waited an hour for one."""
        def check(line, call):
            hub = self.failed(line, call)
            done = hub.release_sh(hub.tag)
            self.assertEqual(done.returncode, 0, (line, call, done.stdout + done.stderr))
            self.assert_out(hub, (line, call))

        self.each(self.most, check)

    @ON_MAC
    def test_release_sh_goes_on_after_itself(self):
        def check(line, call):
            hub = ready(self, line)
            hub.fail_once(call)
            done = hub.release_sh(hub.tag)
            self.assertNotEqual(done.returncode, 0, (line, call))
            if call in CALLS:
                self.assert_nothing_public(hub, (line, call))
            # publish-10: a tag that exists only on this Mac was in the way of the next try.
            if call in ("release create", "push the tag"):
                self.assertNotIn(hub.tag, hub.git("tag", cwd=hub.root / "mac").splitlines(), (line, call))
            done = hub.release_sh(hub.tag)
            self.assertEqual(done.returncode, 0, (line, call, done.stdout + done.stderr))
            self.assert_out(hub, (line, call))

        self.each([*self.most, (2, "repo clone"), (2, "push to the tap"), (2, "api")], check)

    @ON_MAC
    def test_the_workflow_goes_on_after_release_sh(self):
        def check(line, call):
            hub = ready(self, line)
            hub.fail_once(call)
            self.assertNotEqual(hub.release_sh(hub.tag).returncode, 0, (line, call))
            hub.publish(one(hub))
            self.assert_out(hub, (line, call))

        self.each(self.most, check)

    @ON_MAC
    def test_a_beta_goes_on(self):
        def check(call):
            hub = lines.Hub(self)
            hub.start_next()
            hub.run_ci("v3.0.0-beta.1", hub.git("rev-parse", "next"))
            hub.fail_once(call)
            self.assertNotEqual(hub.release_sh("v3.0.0-beta.1").returncode, 0, call)
            for r in hub.load()["releases"]:
                self.assertTrue(r["tagName"] == "v2.1.0" or r["isDraft"] and r["isPrerelease"], call)
            done = hub.release_sh("v3.0.0-beta.1")
            self.assertEqual(done.returncode, 0, (call, done.stdout + done.stderr))
            release = hub.release("v3.0.0-beta.1")
            self.assertEqual((release["isDraft"], release["isPrerelease"], release["isLatest"]), (False, True, False), call)
            self.assertEqual(hub.load()["tap_prs"], [], call)

        self.each([(c,) for c in CALLS], check)

    @ON_MAC
    def test_answering_no_leaves_a_draft_that_can_go_out_later(self):
        """publish-2: the draft of 3.0.0 is a pre-release already. The notes edited on GitHub stay."""
        def check(line):
            hub = ready(self, line)
            self.assertEqual(hub.release_sh(hub.tag, answers="y\nn\n").returncode, 0)
            self.assert_nothing_public(hub, line)
            hub.release(hub.tag)["body"] += "Edited."
            hub.save()
            done = hub.release_sh(hub.tag, answers="y\n")
            self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
            self.assert_out(hub, line)
            self.assertTrue(hub.release(hub.tag)["body"].endswith("Edited."))

        self.each([(2,), (3,)], check)

    @ON_MAC
    def test_the_workflow_finishes_it_while_release_sh_waits(self):
        """A push to main lets the workflow go on with the draft of release.sh. Its ZIP has another checksum, so
        release.sh must neither replace the published files nor give Homebrew its own checksum."""
        def check(call):
            hub = ready(self, 2)
            (hub.root / "meanwhile").write_text(OTHER_ZIP, encoding="utf-8")
            (hub.root / "at").write_text(call, encoding="utf-8")
            done = hub.release_sh("v2.1.1")
            self.assertNotEqual(done.returncode, 0, call)
            self.assertIn("changed while this ran", done.stderr, call)
            zip_file = next((hub.root / "assets" / "v2.1.1").glob("*.zip"))
            self.assertEqual(zip_file.read_text(encoding="utf-8"), "the workflow's ZIP", call)
            self.assertEqual(hub.load()["tap_prs"], [], call)
            done = hub.release_sh("v2.1.1")
            self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
            self.assert_out(hub, call)

        self.each([("run download",), ("release view",)], check)

    def test_a_withdrawn_release_does_not_come_back_by_itself(self):
        """Somebody deletes a bad release and keeps its tag. The next push must leave it at that."""
        def check(line):
            hub = ready(self, line)
            hub.publish(one(hub))
            hub.state["releases"] = [r for r in hub.state["releases"] if r["tagName"] != hub.tag]
            hub.save()
            hub.write("docs/x.md", "x")
            hub.commit("Docs")
            found, code, text = hub.find()
            self.assertEqual((found, code), ([], 0), line)
            self.assertIn("withdrawn", text)
            self.assertEqual(one(hub, by_hand=True)["tag"], hub.tag)

        self.each([(2,), (3,)], check)

    def test_a_tag_on_another_commit_is_an_error(self):
        hub = ready(self, 2)
        hub.write("docs/x.md", "x")
        other = hub.commit("Docs")
        hub.git("push", "-q", "origin", f"{other}:refs/tags/v2.1.1")
        hub.state["releases"].insert(0, {**lines.published("v2.1.1")[0], "isDraft": True, "body": ""})
        hub.save()
        for by_hand in (False, True):
            found, code, text = hub.find(by_hand)
            self.assertEqual((found, code), ([], 1), text)
            self.assertIn("not on the release commit", text)

    def test_github_not_answering_is_not_a_missing_release(self):
        """Otherwise a second draft would appear beside the first."""
        hub = ready(self, 2)
        entry = one(hub)
        hub.fail_once("release list")
        self.assertEqual(hub.find()[:2], ([], 1))
        hub.fail_once("release list")
        self.assertEqual(hub.publish(entry, fails=True), WORKFLOW_STEP)
        self.assertEqual(len(hub.load()["releases"]), 1)


class Meanwhile(Case):
    """publish-5: something else comes out between the plan and the publishing."""

    def during(self, hub, change):
        (hub.root / "meanwhile").write_text(
            "import json, os\nfrom pathlib import Path\n"
            "p = Path(os.environ['HUB']) / 'state.json'\ns = json.loads(p.read_text())\nr = s['releases']\n"
            f"{change}\np.write_text(json.dumps(s))\n", encoding="utf-8")

    def ways(self, hub):
        """The release job and release.sh, both with the plan of before."""
        entry = one(hub)
        yield lambda: hub.publish(entry)
        if shutil.which("plutil"):
            yield lambda: self.assertEqual(hub.release_sh(hub.tag).returncode, 0)

    def test_a_newer_2x(self):
        for i in range(2 if shutil.which("plutil") else 1):
            hub = ready(self, 2)
            self.during(hub, "for x in r: x['isLatest'] = False\n"
                             "r.insert(0, dict(tagName='v2.1.2', isDraft=False, isPrerelease=False, isLatest=True, body=''))")
            list(self.ways(hub))[i]()
            self.assertTrue(hub.release("v2.1.2")["isLatest"])
            release = hub.release("v2.1.1")
            self.assertEqual((release["isDraft"], release["isPrerelease"], release["isLatest"]), (False, False, False))
            self.assertEqual(hub.load()["tap_prs"], [])

    def test_the_owner_promotes_3_0_0_while_3_0_1_is_signed(self):
        for i in range(2 if shutil.which("plutil") else 1):
            hub = ready(self, 3)
            hub.publish(one(hub))
            hub.release_pr("patch")
            hub.tag = "v3.0.1"
            self.during(hub, "for x in r: x['isPrerelease'] = False")
            list(self.ways(hub))[i]()
            release = hub.release("v3.0.1")
            self.assertEqual((release["isDraft"], release["isPrerelease"], release["isLatest"]), (False, False, False))
            self.assertTrue(hub.release("v2.1.0")["isLatest"])
            self.assertEqual(hub.load()["tap_prs"], ["workspacemenu-3.0.1"])


@ON_MAC
class Promote(Case):
    """publish-3 and offer-promote-once: a promotion that failed was over. The release was public, Homebrew never
    heard of it, and the second try said that there was nothing to promote."""

    def out(self):
        """3.0.0 is a pre-release."""
        hub = ready(self, 3)
        hub.publish(one(hub))
        hub.clear_log()
        return hub

    def promote(self, hub, *more, tag="v3.0.0"):
        return hub.release_sh("--promote", *more, tag)

    def assert_promoted(self, hub, branch="workspacemenu-3.0.0", latest="v2.1.0", note=""):
        release = hub.release("v3.0.0")
        self.assertEqual((release["isDraft"], release["isPrerelease"]), (False, False), note)
        self.assertEqual([r["tagName"] for r in hub.state["releases"] if r["isLatest"]], [latest], note)
        self.assertEqual(hub.state["tap_prs"], [branch], note)
        text = hub.git("show", f"{branch}:Casks/workspacemenu.rb", cwd=hub.root / "tap")
        self.assertIn(f'version "3.0.0"\n      sha256 "{published_sha256(hub, "v3.0.0")}"', text, note)

    def test_every_failure_can_be_repeated(self):
        def check(call):
            hub = self.out()
            hub.fail_once(call)
            done = self.promote(hub)
            self.assertNotEqual(done.returncode, 0, call)
            if call != "release download":  # before the question; nothing began yet
                self.assertIn("Run the same command again", done.stderr, call)
            # Public only when the tap has the branch.
            self.assertEqual(hub.release("v3.0.0")["isPrerelease"], call != "api", call)
            self.assertEqual(hub.tap_cask("3.0.0") is not None, call in ("release edit", "api"), call)
            again = self.promote(hub)
            self.assertEqual(again.returncode, 0, (call, again.stdout + again.stderr))
            self.assert_promoted(hub, note=call)

        self.each([(c,) for c in ("release download", "repo clone", "push to the tap", "release edit", "api")], check)

    def test_a_cask_that_cannot_be_changed_stops_it_before_anything_is_public(self):
        hub = self.out()
        path = hub.root / "tap/Casks/workspacemenu.rb"
        path.write_text(path.read_text(encoding="utf-8").replace("sha256", "sha512"), encoding="utf-8")
        hub.git("commit", "-qam", "Somebody rewrote it", cwd=hub.root / "tap")
        self.assertNotEqual(self.promote(hub).returncode, 0)
        self.assertTrue(hub.release("v3.0.0")["isPrerelease"])
        self.assertEqual(hub.load()["tap_prs"], [])

    def test_a_2x_release_between_two_tries(self):
        """The branch of the first try would take Homebrew back to 2.1.0 for everyone on macOS 14."""
        hub = self.out()
        hub.fail_once("release edit")
        self.assertNotEqual(self.promote(hub).returncode, 0)
        path = hub.root / "tap/Casks/workspacemenu.rb"
        path.write_text(path.read_text(encoding="utf-8").replace('version "2.1.0"', 'version "2.1.1"'), encoding="utf-8")
        hub.git("commit", "-qam", "workspacemenu 2.1.1", cwd=hub.root / "tap")
        done = self.promote(hub)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn("workspacemenu-3.0.0 is out of date", done.stderr)
        self.assert_promoted(hub, branch="workspacemenu-3.0.0-2")
        text = hub.git("show", "workspacemenu-3.0.0-2:Casks/workspacemenu.rb", cwd=hub.root / "tap")
        self.assertNotIn('"2.1.0"', text)

    def test_when_homebrew_has_it_nothing_is_left_to_do(self):
        hub = self.out()
        self.assertEqual(self.promote(hub).returncode, 0)
        hub.git("merge", "-q", "workspacemenu-3.0.0", cwd=hub.root / "tap")
        hub.git("branch", "-q", "-D", "workspacemenu-3.0.0", cwd=hub.root / "tap")
        hub.load()["tap_prs"].clear()
        hub.save()
        done = self.promote(hub)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn("Homebrew already has 3.0.0", done.stderr)
        self.assertEqual(hub.load()["tap_prs"], [])
        self.assertIn('version "3.0.0"', cask_on_main(hub))

    def test_answering_no_changes_nothing(self):
        hub = self.out()
        self.assertNotEqual(hub.release_sh("--promote", "v3.0.0", answers="n\n").returncode, 0)
        self.assertTrue(hub.release("v3.0.0")["isPrerelease"])
        self.assertIsNone(hub.tap_cask("3.0.0"))

    def test_latest_moves_only_when_asked_and_the_next_2x_takes_it_back(self):
        """offer-latest-falls-to-3"""
        hub = self.out()
        dry = hub.release_sh("--dry-run", "--promote", "--latest", "v3.0.0")
        self.assertIn("also where it cannot run", dry.stdout)
        self.assertTrue(hub.release("v3.0.0")["isPrerelease"])
        self.assertEqual(self.promote(hub).returncode, 0)
        self.assert_promoted(hub)
        done = self.promote(hub, "--latest")  # later, on its own
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assert_promoted(hub, latest="v3.0.0")
        hub.git("switch", "-q", "release/2.x")
        hub.release_pr("patch")
        hub.publish(one(hub))
        self.assertTrue(hub.release("v2.1.1")["isLatest"])
        self.assertFalse(hub.release("v3.0.0")["isLatest"])

    def test_latest_needs_promote(self):
        hub = ready(self, 2)
        hub.clear_log()
        self.assertEqual(hub.release_sh("--latest", "v2.1.1").returncode, 2)
        self.assertEqual(hub.log(), [])


class Rules(Case):
    def test_a_beta_without_its_mark_does_not_promote_3_0(self):
        """offer-unmarked-beta-promotes, from end to end"""
        hub = ready(self, 3)
        hub.publish_by_hand("v3.0.0-beta.1", sha="next")
        self.assertFalse(hub.release("v3.0.0-beta.1")["isPrerelease"])
        hub.publish(one(hub))
        self.assert_out(hub)

    def test_homebrew_never_goes_back(self):
        """An old job that is run again, after a later version came out."""
        hub = ready(self, 2)
        entry = one(hub)
        hub.publish(entry)
        hub.release_pr("patch")
        hub.publish(one(hub))
        hub.state["tap_prs"].clear()
        hub.save()
        hub.publish(entry)
        self.assertEqual(hub.load()["tap_prs"], [])
        self.assertTrue(hub.release("v2.1.2")["isLatest"])

    def test_a_missing_ci_run_is_an_error_after_a_while(self):
        """publish-7: release/2.x is cut without its line in ci.yml. The check waited for ever, and was green."""
        hub = lines.Hub(self)
        hub.git("branch", "release/2.x", "main")
        hub.git("push", "-q", "origin", "release/2.x")
        hub.git("switch", "-q", "release/2.x")
        hub.env["GIT_COMMITTER_DATE"] = "2026-01-01T00:00:00Z"
        sha = hub.release_pr("patch")
        hub.state["runs"] = [r for r in hub.state["runs"] if r["sha"] != sha]
        hub.save()
        found, code, text = hub.find()
        self.assertEqual((found, code), ([], 1), text)
        self.assertIn("Does ci.yml on release/2.x run for pushes to release/2.x?", text)

    @ON_MAC
    @unittest.skipUnless(Path("/usr/bin/python3").exists(), "needs the system's Python")
    def test_with_the_python_that_macos_has(self):
        """publish-8: 3.9 does not know tarfile's filter, so every release.sh stopped before it began."""
        def check(line):
            hub = ready(self, line)
            workflow.tool(hub.bin, "python3", 'exec /usr/bin/python3 "$@"\n')
            done = hub.release_sh(hub.tag)
            self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
            self.assert_out(hub, line)
            if line == 3:
                done = hub.release_sh("--promote", hub.tag)
                self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

        self.each([(2,), (3,)], check)

    def test_a_run_without_work_does_not_push_out_a_waiting_one(self):
        """publish-9: only runs that pass the check job's condition share the group in which one waits."""
        text = " ".join(lines.RELEASE_YML.read_text(encoding="utf-8").split())
        condition = re.search(r"check: if: >- (.+?) runs-on:", text)[1]
        group = re.search(r"group: >- \$\{\{ \((.+?)\) && 'release' \|\| github\.run_id \}\}", text)[1]
        self.assertEqual(group, condition)

    @ON_MAC
    def test_a_beta_that_lacks_the_last_release_is_refused(self):
        """publish-11: 3.1.0-beta.1 from a next without 3.0.0 would take fixes away from testers."""
        hub = ready(self, 3)
        hub.publish(one(hub))
        done = hub.release_sh("--dry-run", "v3.1.0-beta.1")
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("next does not have v3.0.0 yet", done.stderr)
        hub.git("switch", "-q", "next")
        hub.git("merge", "-q", "--no-ff", "--no-edit", "main")
        hub.write("CHANGELOG-3.0.md", lines.CHANGELOG_3)
        hub.commit("Start 3.1")
        done = hub.release_sh("--dry-run", "v3.1.0-beta.1")
        self.assertEqual(done.returncode, 0, done.stderr)

    def test_beta_notes_say_how_to_keep_homebrew_away(self):
        """offer-brew-overwrites-test"""
        folder = lines.Notes.folder(self, "2.1.0", "15.4", lines.CHANGELOG_3)
        notes = lines.prepare_release.notes(folder, "3.0.0-beta.1")
        self.assertEqual(notes.count("brew pin --cask cliecy/tap/workspacemenu"), 2)
        self.assertEqual(notes.count("brew unpin --cask cliecy/tap/workspacemenu"), 2)


if __name__ == "__main__":
    unittest.main()
