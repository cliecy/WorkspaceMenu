"""A release that fails half way must go out with the next try, whoever makes it.

The real steps of release.yml and the real release.sh run in throwaway git repositories. A stand-in for `gh` keeps the
releases in a JSON file and can fail at any call; signing is replaced."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

project = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_workflows as workflow  # noqa: E402

RELEASE_YML = project / ".github/workflows/release.yml"
REPO = "cliecy/WorkspaceMenu"
PLIST = "WorkspaceMenu/Info.plist"
ZIP = "WorkspaceMenu-2.1.1-macOS-universal.zip"

FAKE_GH = r'''#!/usr/bin/env python3
import json, os, shutil, subprocess, sys
from pathlib import Path
hub = Path(os.environ["HUB"])
state = json.loads((hub / "state.json").read_text())
a = sys.argv[1:]
call = " ".join(a)
with open(hub / "log", "a") as log:
    log.write(call + "\n")
fail = hub / "fail"  # "release edit": this call fails once
if fail.exists() and call.startswith(fail.read_text()):
    fail.unlink()
    sys.exit("HTTP 502")
at = hub / "at"  # "release view": right before this call, the script `meanwhile` runs
if at.exists() and call.startswith(at.read_text()):
    at.unlink()
    subprocess.run([sys.executable, hub / "meanwhile"], check=True)
    state = json.loads((hub / "state.json").read_text())
def opt(name, default=None):
    return a[a.index(name) + 1] if name in a else default
def show(value):
    text = json.dumps(value)
    if "--jq" in a:
        text = subprocess.run(["jq", "-r", opt("--jq")], input=text, capture_output=True, text=True, check=True).stdout
    print(text.rstrip("\n"))
def save():
    (hub / "state.json").write_text(json.dumps(state))
releases = state["releases"]
mine = [r for r in releases if len(a) > 2 and r["tagName"] == a[2]]
if a[:2] == ["run", "list"]:
    runs = [r for r in state["runs"] if r["headSha"] == opt("--commit", r["headSha"]) and r["ref"] == opt("--branch", r["ref"])]
    show(runs[:int(opt("--limit"))])
elif a[:2] == ["run", "download"]:
    shutil.copytree(hub / "artifact", opt("-D"), dirs_exist_ok=True)
elif a[:2] == ["release", "list"]:
    show(releases)
elif a[:2] == ["release", "create"]:
    if "--verify-tag" in a and subprocess.run(["git", "ls-remote", "--exit-code", str(hub / "origin.git"), "refs/tags/" + a[2]],
                                              capture_output=True).returncode:
        sys.exit("tag does not exist")
    releases.insert(0, {"tagName": a[2], "isDraft": "--draft" in a, "isLatest": False, "body": Path(opt("--notes-file")).read_text()})
    save()
    for f in a[3:]:
        if f.endswith((".zip", ".sha256")):
            (hub / "assets").mkdir(exist_ok=True)
            shutil.copy(f, hub / "assets")
elif not mine and a[0] == "release":
    sys.exit("release not found")
elif a[:2] == ["release", "view"]:
    show(mine[0])
elif a[:2] == ["release", "upload"]:
    (hub / "assets").mkdir(exist_ok=True)
    for f in a[3:]:
        if f.endswith((".zip", ".sha256")):
            if (hub / "assets" / Path(f).name).exists() and "--clobber" not in a:
                sys.exit("asset already exists")
            shutil.copy(f, hub / "assets")
elif a[:2] == ["release", "download"]:
    for i, x in enumerate(a):
        if x == "-p" and opt("-O") == "-":
            print((hub / "assets" / a[i + 1]).read_text(), end="")
        elif x == "-p":
            to = Path(opt("-D")) / a[i + 1]
            if to.exists() and "--clobber" not in a:
                sys.exit(f"{to} already exists")
            shutil.copy(hub / "assets" / a[i + 1], to)
elif a[:2] == ["release", "edit"]:
    mine[0]["isDraft"] = "--draft=false" not in a
    for r in releases:
        r["isLatest"] = r is mine[0]
    save()
elif a[:2] == ["repo", "clone"]:
    os.execvp("git", ["git", "clone", "-q", str(hub / "tap"), a[3]])
elif a[0] == "api" and "/pulls?" in a[1]:
    show([{"html_url": "https://github.com/cliecy/homebrew-tap/pull/" + b} for b in state["tap_prs"] if a[1].endswith("head=cliecy:" + b)])
elif a[:2] == ["pr", "create"] or a[0] == "api":
    state["tap_prs"].append(opt("--head") or next(x for x in a if x.startswith("head="))[5:])
    save()
else:
    sys.exit("stand-in for gh does not know: " + call)
'''

# Signing twice never gives the same file: the signature holds the time.
SIGN = '''#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/release-2.1.1 && cd build/release-2.1.1
echo "signed $(uuidgen)" > "%(zip)s"
shasum -a 256 "%(zip)s" > "%(zip)s.sha256"
''' % {"zip": ZIP}

CASK = 'cask "workspacemenu" do\n  version "%s"\n  sha256 "%s"\n\n  url "x"\nend\n'

# Everything that can fail between the signed ZIP and the published release.
CALLS = ["release create", "push the tag", "release upload", "release download", "release edit"]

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
folder = hub / "assets"
folder.mkdir(parents=True, exist_ok=True)
name = "WorkspaceMenu-2.1.1-macOS-universal.zip"
(folder / name).write_text("the workflow's ZIP")
(folder / (name + ".sha256")).write_text(hashlib.sha256(b"the workflow's ZIP").hexdigest() + "  " + name + "\\n")
'''


class Hub:
    """2.1.0 is out, and the 2.1.1 release PR was merged with green CI."""

    def __init__(self, test):
        self.root = Path(tempfile.mkdtemp())
        test.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        (self.root / "bin").mkdir()
        (self.root / "bin/gh").write_text(FAKE_GH, encoding="utf-8")
        (self.root / "bin/gh").chmod(0o755)
        workflow.tool(self.root / "bin", "uname", "echo Darwin\n")
        self.env = {"PATH": f"{self.root / 'bin'}:{os.environ['PATH']}", "HUB": self.root, "REPO": REPO, "GH_TOKEN": "x",
                    "TAP_TOKEN": "t", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_AUTHOR_NAME": "t", "GIT_COMMITTER_NAME": "t",
                    "GIT_AUTHOR_EMAIL": "t@example.com", "GIT_COMMITTER_EMAIL": "t@example.com",
                    # The workflow reaches the tap over https; here it is a local repository.
                    "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": f"url.{self.root / 'tap'}.insteadOf",
                    "GIT_CONFIG_VALUE_0": "https://x-access-token:t@github.com/cliecy/homebrew-tap.git"}
        self.clone = self.root / "clone"
        self.git("init", "-q", "--bare", "-b", "main", "origin.git", cwd=self.root)
        self.git("clone", "-q", "origin.git", "clone", cwd=self.root)
        self.git("switch", "-q", "-c", "main")
        for name in ("prepare_release.py", "package.sh", "release.sh"):
            self.write(f"scripts/{name}", (project / "scripts" / name).read_text(encoding="utf-8"))
        self.write("scripts/sign-package.sh", SIGN)
        plist = (project / PLIST).read_text(encoding="utf-8")
        self.write(PLIST, re.sub(r"(<key>CFBundleShortVersionString</key>\s*<string>)[^<]*", r"\g<1>2.1.1", plist))
        self.write("CHANGELOG.md", "## English\n\n### Unreleased\n\n### v2.1.1\n\n- A fix.\n\n"
                                   "## 简体中文\n\n### 未发布\n\n### v2.1.1\n\n- 修复。\n")
        self.state = {"releases": [{"tagName": "v2.1.0", "isDraft": False, "isLatest": True, "body": ""}], "runs": [], "tap_prs": []}
        self.sha = self.push("Release 2.1.1")
        self.write("tap/Casks/workspacemenu.rb", CASK % ("2.1.0", "a" * 64), self.root)
        for command in (["init", "-q", "-b", "main"], ["add", "-A"], ["commit", "-qm", "tap"]):
            self.git(*command, cwd=self.root / "tap")

    def write(self, rel, text, root=None):
        path = (root or self.clone) / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def git(self, *args, cwd=None):
        done = subprocess.run(["git", *args], cwd=cwd or self.clone, env={**os.environ, **{k: str(v) for k, v in self.env.items()}},
                              capture_output=True, text=True)
        if done.returncode:
            raise AssertionError(f"git {' '.join(args)}: {done.stderr}")
        return done.stdout.strip()

    def save(self):
        (self.root / "state.json").write_text(json.dumps(self.state), encoding="utf-8")

    def load(self):
        self.state = json.loads((self.root / "state.json").read_text(encoding="utf-8"))
        return self.state

    def push(self, message):
        """A push to main that CI passes. The tag that the workflow pushes gets no run, as on GitHub."""
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", message)
        self.git("push", "-q", "origin", "main")
        sha = self.git("rev-parse", "HEAD")
        if (self.root / "state.json").exists():
            self.load()
        self.state["runs"].insert(0, {"databaseId": len(self.state["runs"]) + 1, "ref": "main", "headSha": sha,
                                      "status": "completed", "conclusion": "success"})
        self.save()
        self.write("artifact/ZIP", "CI's build", self.root)
        return sha

    def fail_once(self, call):
        hook = self.root / "origin.git/hooks/pre-receive"
        if call == "push the tag":
            hook.write_text('#!/bin/bash\ngrep -q refs/tags/ || exit 0\nrm "$0"\nexit 1\n', encoding="utf-8")
            hook.chmod(0o755)
        else:
            (self.root / "fail").write_text(call, encoding="utf-8")

    def runner(self):
        folder = Path(tempfile.mkdtemp(dir=self.root))
        (folder / "tmp").mkdir()
        self.git("clone", "-q", str(self.root / "origin.git"), str(folder / "work"), cwd=self.root)
        return folder

    def check(self, by_hand=False):
        """The check job of the workflow: its outputs, its exit code and what it printed."""
        folder = self.runner()
        (folder / "out").touch()
        script = workflow.step(RELEASE_YML, "Find the release commit")
        script = script.replace("${{ github.event_name }}", "workflow_dispatch" if by_hand else "workflow_run")
        done = workflow.run(script, folder / "work", {**self.env, "GITHUB_OUTPUT": folder / "out"})
        return (dict(l.split("=", 1) for l in (folder / "out").read_text(encoding="utf-8").splitlines()), done.returncode,
                done.stdout + done.stderr)

    def release_job(self, found):
        """The release job, on a new runner. Returns the step that failed, or None."""
        folder = self.runner()
        env = {**self.env, "RUNNER_TEMP": folder / "tmp", **{k.upper(): v for k, v in found.items()}}
        for name in ("Check out the release commit", "Download the CI build", "Sign (scripts/sign-package.sh release)",
                     "Tag, upload and publish", "Open the Homebrew tap PR"):
            script = workflow.step(RELEASE_YML, name)
            if not shutil.which("plutil"):
                script = script.replace("sed -i ''", "sed -i")  # GNU sed
            done = workflow.run(script, folder / "work", env)
            if done.returncode:
                self.output = done.stdout + done.stderr
                return name
        return None

    def release_sh(self, *args, answers="y\ny\n"):
        mac = self.root / "mac"
        if not mac.exists():
            self.git("clone", "-q", str(self.root / "origin.git"), str(mac), cwd=self.root)
        env = {**os.environ, **{k: str(v) for k, v in self.env.items()}}
        # It waits 30 seconds between looks at CI. A test that gets there would wait for an hour.
        workflow.tool(self.root / "bin", "sleep", "echo 'waited for CI' >&2; kill $PPID\n")
        return subprocess.run(["/bin/bash", "scripts/release.sh", *(args or ["v2.1.1"])], cwd=mac, env=env, input=answers,
                              capture_output=True, text=True, timeout=60)


class Repeat(unittest.TestCase):
    def setUp(self):
        self.hub = Hub(self)

    def assert_out(self, hub, note=""):
        """2.1.1 is published once, on the release commit, and Homebrew gets the ZIP that people download."""
        hub.load()
        release = [r for r in hub.state["releases"] if r["tagName"] == "v2.1.1"]
        self.assertEqual([(r["isDraft"], r["isLatest"]) for r in release], [(False, True)], note)
        self.assertIn("- A fix.", release[0]["body"], note)
        self.assertEqual(hub.git("ls-remote", "origin", "refs/tags/v2.1.1").split()[0], hub.sha, note)
        checksum = (hub.root / "assets" / f"{ZIP}.sha256").read_text(encoding="utf-8").split()[0]
        done = subprocess.run(["shasum", "-a", "256", "-c", f"{ZIP}.sha256"], cwd=hub.root / "assets", capture_output=True)
        self.assertEqual(done.returncode, 0, note)
        self.assertEqual(hub.state["tap_prs"], ["workspacemenu-2.1.1"], note)
        cask = hub.git("show", "workspacemenu-2.1.1:Casks/workspacemenu.rb", cwd=hub.root / "tap")
        self.assertEqual(cask + "\n", CASK % ("2.1.1", checksum), note)
        self.assertEqual(hub.check()[:2], ({}, 0), note)

    def test_a_release_that_works(self):
        found, code, text = self.hub.check()
        self.assertEqual((found.get("sha"), found.get("tag"), code), (self.hub.sha, "v2.1.1", 0), text)
        self.assertIsNone(self.hub.release_job(found))
        self.assert_out(self.hub)

    def each(self, calls, check):
        """Every failure has its own repository, so they can run side by side."""
        with ThreadPoolExecutor(4) as pool:
            list(pool.map(check, calls))

    def failed(self, call):
        hub = Hub(self)
        hub.fail_once(call)
        self.assertEqual(hub.release_job(hub.check()[0]), "Tag, upload and publish", call)
        return hub

    def test_the_next_push_and_run_workflow_go_on(self):
        def check(call):
            hub = self.failed(call)
            by_hand = hub.check(by_hand=True)
            hub.push("Docs")
            found, code, text = hub.check()
            self.assertEqual((found.get("sha"), code), (hub.sha, 0), (call, text))
            self.assertEqual(by_hand[:2], (found, 0), call)
            self.assertIsNone(hub.release_job(found), call)
            self.assert_out(hub, call)

        self.each(CALLS, check)

    def test_the_same_job_runs_again(self):
        """Re-run failed jobs, with the tap calls as well: the release is out by then, and only the PR is missing."""
        def check(call):
            hub = Hub(self)
            found = hub.check()[0]
            hub.fail_once(call)
            self.assertIsNotNone(hub.release_job(found), call)
            self.assertIsNone(hub.release_job(found), call)
            self.assert_out(hub, call)
            # And once more, when everything is done.
            self.assertIsNone(hub.release_job(found), call)
            self.assert_out(hub, call)

        self.each([*CALLS, "api"], check)

    @unittest.skipUnless(shutil.which("plutil"), "release.sh needs macOS")
    def test_release_sh_goes_on_after_the_workflow(self):
        def check(call):
            hub = self.failed(call)
            done = hub.release_sh()
            self.assertEqual(done.returncode, 0, (call, done.stdout + done.stderr))
            self.assert_out(hub, call)

        self.each(CALLS, check)

    @unittest.skipUnless(shutil.which("plutil"), "release.sh needs macOS")
    def test_release_sh_goes_on_after_itself(self):
        def check(call):
            hub = Hub(self)
            hub.fail_once(call)
            self.assertNotEqual(hub.release_sh().returncode, 0, call)
            done = hub.release_sh()
            self.assertEqual(done.returncode, 0, (call, done.stdout + done.stderr))
            self.assert_out(hub, call)

        self.each([*CALLS, "repo clone", "api", "pr create"], check)

    @unittest.skipUnless(shutil.which("plutil"), "release.sh needs macOS")
    def test_an_edited_draft_keeps_its_notes(self):
        """Answer no, edit the draft on GitHub, run it again."""
        self.assertEqual(self.hub.release_sh(answers="y\nn\n").returncode, 0)
        self.hub.load()["releases"][0]["body"] += "Edited."
        self.hub.save()
        self.assertEqual(self.hub.release_sh(answers="y\n").returncode, 0)
        self.assert_out(self.hub)
        self.assertTrue(self.hub.state["releases"][0]["body"].endswith("Edited."))

    @unittest.skipUnless(shutil.which("plutil"), "release.sh needs macOS")
    def test_the_workflow_finishes_it_while_release_sh_waits(self):
        """A push to main lets the workflow go on with the draft of release.sh. Its ZIP has another checksum, so
        release.sh must neither replace the published files nor give Homebrew its own checksum."""
        def check(call):
            hub = Hub(self)
            (hub.root / "meanwhile").write_text(OTHER_ZIP, encoding="utf-8")
            (hub.root / "at").write_text(call, encoding="utf-8")
            done = hub.release_sh()
            self.assertNotEqual(done.returncode, 0, call)
            self.assertIn("changed while this ran", done.stderr, call)
            zip_file = next((hub.root / "assets").glob("*.zip"))
            self.assertEqual(zip_file.read_text(encoding="utf-8"), "the workflow's ZIP", call)
            self.assertEqual(hub.load()["tap_prs"], [], call)
            done = hub.release_sh()
            self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
            self.assert_out(hub, call)

        self.each(["run download", "release view"], check)

    def test_a_withdrawn_release_does_not_come_back_by_itself(self):
        """Somebody deletes a bad release. The tag stays, and the next push must leave it at that."""
        self.hub.release_job(self.hub.check()[0])
        self.hub.load()["releases"].pop(0)
        self.hub.save()
        self.hub.push("Docs")
        found, code, text = self.hub.check()
        self.assertEqual((found, code), ({}, 0))
        self.assertIn("withdrawn", text)
        self.assertEqual(self.hub.check(by_hand=True)[0].get("tag"), "v2.1.1")

    def test_a_tag_on_another_commit_is_an_error(self):
        other = self.hub.push("Docs")
        self.hub.git("push", "-q", "origin", f"{other}:refs/tags/v2.1.1")
        self.hub.state["releases"].insert(0, {"tagName": "v2.1.1", "isDraft": True, "isLatest": False, "body": ""})
        self.hub.save()
        found, code, text = self.hub.check()
        self.assertEqual((found, code), ({}, 1))
        self.assertIn("not on the release commit", text)

    def test_github_not_answering_is_not_a_missing_release(self):
        """Otherwise a second draft would appear beside the first."""
        found = self.hub.check()[0]
        self.hub.fail_once("release list")
        self.assertEqual(self.hub.check()[:2], ({}, 1))
        self.hub.fail_once("release list")
        self.assertEqual(self.hub.release_job(found), "Tag, upload and publish")
        self.assertEqual(len(self.hub.load()["releases"]), 1)

    def test_homebrew_never_goes_back(self):
        """An old job that is run again, after a later version reached Homebrew."""
        found = self.hub.check()[0]
        self.assertIsNone(self.hub.release_job(found))
        self.hub.write("tap/Casks/workspacemenu.rb", CASK % ("2.1.10", "b" * 64), self.hub.root)
        self.hub.git("commit", "-qam", "2.1.10", cwd=self.hub.root / "tap")
        self.hub.git("branch", "-q", "-D", "workspacemenu-2.1.1", cwd=self.hub.root / "tap")
        self.hub.load()["tap_prs"].clear()
        self.hub.save()
        self.assertIsNone(self.hub.release_job(found))
        if shutil.which("plutil"):
            self.assertIn("2.1.10, which is newer", self.hub.release_sh().stdout)
        self.assertEqual(self.hub.load()["tap_prs"], [])


if __name__ == "__main__":
    unittest.main()
