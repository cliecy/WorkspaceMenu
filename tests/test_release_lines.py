"""Version 2 and version 3 beside each other: what publishes, from where, and who gets to see it.

Everything runs in throwaway git repositories with a stand-in for GitHub. tests/fixtures/release-2.x holds the
release files as they were on main before 3.0, so that the 2.x path can be compared with what it used to do.
"""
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
sys.path.insert(0, str(project / "scripts"))
import cask  # noqa: E402
import prepare_release  # noqa: E402
import release_plan  # noqa: E402
import test_workflows as workflow  # noqa: E402

OLD = project / "tests/fixtures/release-2.x"
RELEASE_YML = project / ".github/workflows/release.yml"
PLIST = release_plan.PLIST
SHA_A, SHA_B, SHA_C = "a" * 64, "b" * 64, "c" * 64

# Just enough of gh. State is one JSON file; every call is logged.
FAKE_GH = r'''#!/usr/bin/env python3
import json, os, shutil, subprocess, sys
from pathlib import Path
hub = Path(os.environ["HUB"])
state = json.loads((hub / "state.json").read_text())
a = sys.argv[1:]
with open(hub / "log", "a") as log:
    log.write(" ".join(" ".join(a).split()) + "\n")
fail = hub / "fail"  # "release edit": this call fails once
if fail.exists() and " ".join(a).startswith(fail.read_text()):
    fail.unlink()
    sys.exit("HTTP 502")
at = hub / "at"  # "release view": right before this call, the script `meanwhile` runs
if at.exists() and " ".join(a).startswith(at.read_text()):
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
if a[:2] == ["run", "list"]:
    runs = [r for r in state["runs"] if r["sha"] == opt("--commit", r["sha"]) and r["ref"] == opt("--branch", r["ref"])]
    show([{"databaseId": r["id"], "headSha": r["sha"], "headBranch": r["ref"], "status": r["status"],
           "conclusion": r["conclusion"]} for r in runs[:int(opt("--limit"))]])
elif a[:2] == ["run", "download"]:
    run = next(r for r in state["runs"] if r["id"] == int(a[2]))
    source = hub / "artifacts" / a[2] / opt("-n")
    if not source.is_dir():
        sys.exit("no artifact " + opt("-n"))
    shutil.copytree(source, opt("-D"), dirs_exist_ok=True)
elif a[:2] == ["release", "list"]:
    show([{k: r[k] for k in ("tagName", "isDraft", "isPrerelease", "isLatest")} for r in releases])
elif a[:2] == ["release", "view"]:
    r = next((r for r in releases if r["tagName"] == a[2]), None)
    if not r:
        sys.exit("release not found")
    show(r)
elif a[:2] in (["release", "create"], ["release", "upload"]):
    tag = a[2]
    folder = hub / "assets" / tag
    folder.mkdir(parents=True, exist_ok=True)
    if a[1] == "create":
        releases.insert(0, {"tagName": tag, "isDraft": "--draft" in a, "isPrerelease": "--prerelease" in a,
                            "isLatest": False, "body": Path(opt("--notes-file")).read_text()})
    for f in a[3:]:
        if f.endswith((".zip", ".sha256")):
            shutil.copy(f, folder)
    save()
elif a[:2] == ["release", "download"]:
    for i, x in enumerate(a):
        if x == "-p" and opt("-O") == "-":
            print((hub / "assets" / a[2] / a[i + 1]).read_text(), end="")
        elif x == "-p":
            to = Path(opt("-D")) / a[i + 1]
            if to.exists() and "--clobber" not in a:
                sys.exit(f"{to} already exists")
            shutil.copy(hub / "assets" / a[2] / a[i + 1], to)
elif a[:2] == ["release", "edit"]:
    r = next(r for r in releases if r["tagName"] == a[2])
    if "--draft=false" in a:
        r["isDraft"] = False
    r["isPrerelease"] = "--prerelease" in a or (r["isPrerelease"] and "--prerelease=false" not in a)
    if "--latest" in a or ("--latest=false" not in a and not r["isPrerelease"]):  # GitHub's default is true
        if r["isPrerelease"]:
            sys.exit("a pre-release cannot be the latest release")
        for other in releases:
            other["isLatest"] = other is r
    save()
elif a[:2] == ["repo", "clone"]:
    os.execvp("git", ["git", "clone", "-q", str(hub / "tap"), a[3]])
elif a[0] == "api" and "/pulls?" in a[1]:
    show([{"html_url": "https://github.com/cliecy/homebrew-tap/pull/" + b} for b in state["tap_prs"] if a[1].endswith(":" + b)])
elif a[0] == "api" or a[:2] == ["pr", "create"]:
    state["tap_prs"].append(opt("--head") or next(x for x in a if x.startswith("head="))[5:])
    save()
else:
    sys.exit("stand-in for gh does not know: " + " ".join(a))
'''

SIGN = r'''#!/bin/bash
# Stand-in: the real one needs the identity. It takes CI's ZIP by the same rule and writes the same place.
set -euo pipefail
cd "$(dirname "$0")/.."
version=${WORKSPACEMENU_VERSION:-$(sed -n '/CFBundleShortVersionString/{n;s/.*<string>\(.*\)<.*/\1/p;}' WorkspaceMenu/Info.plist)}
mkdir -p "build/release-$version"
cd "build/release-$version"
cp ../ci/WorkspaceMenu-"$version"-macOS* .
if [[ -f $HUB/meanwhile && ! -f $HUB/at ]]; then python3 "$HUB/meanwhile"; fi  # somebody else publishes something
# Signing twice never gives the same file: the signature holds the time.
for zip in *.zip; do uuidgen >> "$zip"; shasum -a 256 "$zip" > "$zip.sha256"; done
cd ../..
echo "signed by $(cat scripts/package.sh)" >&2
'''

CHANGELOG_3 = "# WorkspaceMenu 3.0\n\n## English\n\n### Unreleased\n\n- Windows glide.\n\n## 简体中文\n\n### 未发布\n\n- 窗口会滑动。\n"


def set_plist(text, version=None, minimum=None):
    if version:
        text = prepare_release.set_plist_value(text, "CFBundleShortVersionString", version)
    if minimum:
        text = prepare_release.set_plist_value(text, "LSMinimumSystemVersion", minimum)
    return text


class Hub:
    """A repository on GitHub, a clone of it, and releases that exist only in a JSON file."""

    def __init__(self, test):
        self.root = Path(tempfile.mkdtemp())
        test.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        self.clone = self.root / "clone"
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.state = {"releases": [], "runs": [], "tap_prs": []}
        self.save()
        (self.bin / "gh").write_text(FAKE_GH, encoding="utf-8")
        (self.bin / "gh").chmod(0o755)
        workflow.tool(self.bin, "uname", "echo Darwin\n")
        self.env = {"PATH": f"{self.bin}:{os.environ['PATH']}", "HUB": self.root, "REPO": release_plan.REPO,
                    "GH_TOKEN": "x", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_AUTHOR_NAME": "t", "GIT_COMMITTER_NAME": "t",
                    "GIT_AUTHOR_EMAIL": "t@example.com", "GIT_COMMITTER_EMAIL": "t@example.com"}
        self.git("init", "-q", "--bare", "-b", "main", str(self.root / "origin.git"), cwd=self.root)
        self.git("clone", "-q", str(self.root / "origin.git"), str(self.clone), cwd=self.root)
        self.git("switch", "-q", "-c", "main")
        tap = self.root / "tap"
        (tap / "Casks").mkdir(parents=True)
        shutil.copy(OLD / "workspacemenu.rb", tap / "Casks")
        for command in (["init", "-q", "-b", "main"], ["add", "-A"], ["commit", "-qm", "tap"]):
            self.git(*command, cwd=tap)
        # main as it is today: 2.x files, version 2.1.0, published and Latest.
        self.write_2x()
        self.commit("Release 2.1.0")
        self.publish_by_hand("v2.1.0", latest=True)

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

    def write(self, rel, text):
        (self.clone / rel).parent.mkdir(parents=True, exist_ok=True)
        (self.clone / rel).write_text(text, encoding="utf-8")

    def write_2x(self):
        plist = (project / PLIST).read_text(encoding="utf-8")
        self.write(PLIST, set_plist(plist, "2.1.0", "14.0"))
        self.write("CHANGELOG.md", "# Changelog\n\n## English\n\n### Unreleased\n\n### v2.1.0\n\n- Old.\n\n"
                                   "## 简体中文\n\n### 未发布\n\n### v2.1.0\n\n- 旧。\n")
        self.write("scripts/prepare_release.py", (OLD / "prepare_release.py").read_text(encoding="utf-8"))
        self.write("scripts/release.sh", (OLD / "release.sh").read_text(encoding="utf-8"))
        self.write("scripts/sign-package.sh", SIGN)
        self.write("scripts/package.sh", "2.x\n")

    def write_3(self):
        """What the 3.0 line changes: the minimum, the release tools and its own notes. Not the version."""
        self.write(PLIST, set_plist((self.clone / PLIST).read_text(encoding="utf-8"), minimum="15.4"))
        for name in ("prepare_release.py", "release_plan.py", "cask.py", "tap.sh", "release.sh"):
            self.write(f"scripts/{name}", (project / "scripts" / name).read_text(encoding="utf-8"))
        self.write("scripts/package.sh", "3.x\n")
        self.write("CHANGELOG-3.0.md", CHANGELOG_3)

    def commit(self, message, ci="success", push=True):
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", message)
        return self.push(ci) if push else self.git("rev-parse", "HEAD")

    def push(self, ci="success"):
        branch = self.git("branch", "--show-current")
        self.git("push", "-q", "origin", branch)
        sha = self.git("rev-parse", "HEAD")
        self.run_ci(branch, sha, ci)
        return sha

    def run_ci(self, ref, sha, conclusion="success"):
        """A push run of CI, with the ZIP that build.sh and package.sh name after Info.plist or the beta tag."""
        done = conclusion != "running"
        run = max((r["id"] for r in self.load()["runs"]), default=0) + 1
        self.state["runs"].insert(0, {"id": run, "ref": ref, "sha": sha,
                                       "status": "completed" if done else "in_progress", "conclusion": conclusion if done else ""})
        self.save()
        text = self.git("show", f"{sha}:{PLIST}")
        minimum = prepare_release.plist_value(text, "LSMinimumSystemVersion")
        version = ref[1:] if "-beta." in ref else prepare_release.plist_value(text, "CFBundleShortVersionString")
        name = f"WorkspaceMenu-{version}-macOS" + ("-universal.zip" if minimum == "14.0" else f"{minimum}-arm64.zip")
        folder = self.root / "artifacts" / str(run) / ("WorkspaceMenu-universal" if minimum == "14.0" else "WorkspaceMenu-arm64")
        shutil.rmtree(folder.parent, ignore_errors=True)
        folder.mkdir(parents=True)
        (folder / name).write_text(f"{name} from {sha}\n", encoding="utf-8")
        checksum = subprocess.run(["shasum", "-a", "256", name], cwd=folder, capture_output=True, text=True, check=True)
        (folder / f"{name}.sha256").write_text(checksum.stdout, encoding="utf-8")

    def publish_by_hand(self, tag, latest=False, prerelease=False, sha="HEAD"):
        self.git("tag", tag, sha)
        self.git("push", "-q", "origin", f"refs/tags/{tag}")
        for r in self.load()["releases"]:
            r["isLatest"] = r["isLatest"] and not latest
        self.state["releases"].insert(0, {"tagName": tag, "isDraft": False, "isPrerelease": prerelease,
                                          "isLatest": latest, "body": ""})
        self.save()

    def release_pr(self, bump):
        """The release PR, squash-merged into the current branch."""
        text = (self.clone / "CHANGELOG.md").read_text(encoding="utf-8")
        text = text.replace("### Unreleased\n", "### Unreleased\n\n- A fix.\n", 1)
        self.write("CHANGELOG.md", text.replace("### 未发布\n", "### 未发布\n\n- 一个修复。\n", 1))
        done = subprocess.run([sys.executable, "-B", "scripts/prepare_release.py", "prepare", "--bump", bump],
                              cwd=self.clone, capture_output=True, text=True)
        if done.returncode:
            raise AssertionError(done.stderr)
        return self.commit(f"Release {done.stdout.strip()}")

    def start_next(self):
        """`next` branched off main, with 3.0 code on it."""
        self.git("switch", "-q", "-c", "next")
        self.write_3()
        self.commit("Build WorkspaceMenu 3 for macOS 15.4 and Apple silicon")
        self.git("switch", "-q", "main")

    def sync_next(self):
        self.git("switch", "-q", "next")
        self.git("merge", "-q", "--no-ff", "--no-edit", "-X", "ours", "main")
        # The merge keeps next's minimum and tools and takes main's version.
        main = self.git("show", f"main:{PLIST}")
        self.write(PLIST, set_plist(main + "\n", minimum="15.4"))
        self.git("add", "-A")
        self.git("commit", "-q", "--amend", "--no-edit")
        self.push()
        self.git("switch", "-q", "main")

    def merge_next(self):
        self.git("switch", "-q", "main")
        self.git("merge", "-q", "--no-ff", "--no-edit", "next")
        return self.push()

    def log(self):
        path = self.root / "log"
        return path.read_text(encoding="utf-8").splitlines() if path.exists() else []

    def clear_log(self):
        (self.root / "log").unlink(missing_ok=True)

    def tags(self):
        return self.git("ls-remote", "--tags", "origin").count("refs/tags/")

    def release(self, tag):
        return next(r for r in self.load()["releases"] if r["tagName"] == tag)

    def assets(self, tag):
        return sorted(p.name for p in (self.root / "assets" / tag).glob("*"))

    # The Release workflow

    def runner(self, name):
        """A fresh checkout of main with full history, as actions/checkout makes it."""
        folder = self.root / f"runner-{name}-{len(list(self.root.glob('runner-*')))}"
        (folder / "tmp").mkdir(parents=True)
        self.git("clone", "-q", str(self.root / "origin.git"), str(folder / "work"), cwd=self.root)
        return folder

    def find(self, by_hand=False):
        """The check job. Returns (releases, exit code, output)."""
        folder = self.runner("check")
        out = folder / "out"
        out.touch()
        # The tools come from main once next is merged; before that this workflow is not on main at all.
        for name in ("release_plan.py", "prepare_release.py"):
            shutil.copy(project / "scripts" / name, folder / "work/scripts" / name)
        done = workflow.run(workflow.step(RELEASE_YML, "Find the release commits"), folder / "work",
                            {**self.env, "GITHUB_OUTPUT": out, "BY_HAND": "yes" if by_hand else ""})
        found = [l for l in out.read_text(encoding="utf-8").splitlines() if l.startswith("releases=")]
        return json.loads(found[0].split("=", 1)[1]) if found else [], done.returncode, done.stdout + done.stderr

    def old_find(self, by_hand=False):
        """The check job as it was before 3.0."""
        folder = self.runner("old-check")
        out = folder / "out"
        out.touch()
        script = workflow.step(OLD / "release.yml", "Find the release commit")
        script = script.replace("${{ github.event_name }}", "workflow_dispatch" if by_hand else "workflow_run")
        done = workflow.run(script, folder / "work", {**self.env, "GITHUB_OUTPUT": out})
        pairs = dict(l.split("=", 1) for l in out.read_text(encoding="utf-8").splitlines())
        return pairs, done.returncode, done.stdout + done.stderr

    def fail_once(self, call):
        """The next call of gh that starts like this fails, or the next push of a tag."""
        hook = self.root / "origin.git/hooks/pre-receive"
        if call == "push the tag":
            hook.write_text('#!/bin/bash\ngrep -q refs/tags/ || exit 0\nrm "$0"\nexit 1\n', encoding="utf-8")
            hook.chmod(0o755)
        elif call == "push to the tap":
            hook = self.root / "tap/.git/hooks/pre-receive"
            hook.write_text('#!/bin/bash\nrm "$0"\nexit 1\n', encoding="utf-8")
            hook.chmod(0o755)
        else:
            (self.root / "fail").write_text(call, encoding="utf-8")

    def publish(self, found, yml=RELEASE_YML, fails=False):
        """The release job for one entry of the matrix. Signing is replaced, the steps are the real ones. With `fails`
        it returns the step that failed."""
        folder = self.runner("release")
        work, tmp = folder / "work", folder / "tmp"
        if yml == RELEASE_YML:
            for name in ("release_plan.py", "cask.py", "tap.sh"):  # on main once next is merged
                if not (work / "scripts" / name).exists():
                    shutil.copy(project / "scripts" / name, work / "scripts" / name)
        env = {**self.env, "RUNNER_TEMP": tmp, "GITHUB_OUTPUT": folder / "out", "TAP_TOKEN": "t",
               **{k.upper(): str(v) for k, v in found.items()}}
        (folder / "out").touch()
        # Reaches the tap over https; the stand-in is a local repository.
        env["GIT_CONFIG_COUNT"] = "1"
        env["GIT_CONFIG_KEY_0"] = f"url.{self.root / 'tap'}.insteadOf"
        env["GIT_CONFIG_VALUE_0"] = "https://x-access-token:t@github.com/cliecy/homebrew-tap.git"
        for name in ("Check out the release commit", "Download the CI build", "Sign (scripts/sign-package.sh release)",
                     "Tag, upload and publish", "Open the Homebrew tap PR"):
            if name.startswith("Open") and yml == RELEASE_YML and "homebrew=yes" not in (folder / "out").read_text():
                break
            script = workflow.step(yml, name)
            if yml != RELEASE_YML and not shutil.which("plutil"):
                script = script.replace("sed -i ''", "sed -i")  # GNU sed
            done = workflow.run(script, work, env)
            if done.returncode and fails:
                self.load()
                return name
            if done.returncode:
                raise AssertionError(f"{name}: {done.stdout}{done.stderr}")
        self.load()
        return None if fails else folder

    def tap_cask(self, version):
        """The cask on the branch that the tap PR would be opened from, or None."""
        done = subprocess.run(["git", "show", f"workspacemenu-{version}:Casks/workspacemenu.rb"],
                              cwd=self.root / "tap", capture_output=True, text=True)
        return done.stdout if done.returncode == 0 else None

    # scripts/release.sh

    def release_sh(self, *args, answers="y\ny\n", script=project / "scripts/release.sh"):
        # It waits 30 seconds between looks at CI. A test that gets there would wait for an hour.
        workflow.tool(self.bin, "sleep", "echo 'waited for CI' >&2; kill $PPID\n")
        self.git("fetch", "-q", "origin")
        shutil.copytree(project / "scripts", self.root / "mac/scripts", dirs_exist_ok=True)
        shutil.copy(script, self.root / "mac/scripts/release.sh")
        mac = self.root / "mac"
        if not (mac / ".git").exists():
            self.git("init", "-q", "-b", "scratch", cwd=mac)
            self.git("remote", "add", "origin", str(self.root / "origin.git"), cwd=mac)
        env = {**os.environ, **{k: str(v) for k, v in self.env.items()}}
        return subprocess.run(["/bin/bash", "scripts/release.sh", *args], cwd=mac, env=env, input=answers,
                              capture_output=True, text=True, timeout=60)


def the_pr(line):
    """The tap PR as `gh api` opens it, written like `gh pr create`, which the 2.x script used."""
    m = re.match(r"api repos/(\S+)/pulls -f title=(.*?) -f head=(\S+) -f base=main -f body=(.*) --jq .html_url$", line)
    return "pr create -R {} --head {} --title {} --body {}".format(m[1], m[3], m[2], m[4]) if m else line


WRITES = re.compile(r"^(release (create|upload|edit)|repo clone|pr create|api .*pulls -f|run download)")


class Names(unittest.TestCase):
    def test_zip_names(self):
        for version, minimum, want in [
            ("2.1.0", "14.0", ("WorkspaceMenu-universal", "WorkspaceMenu-2.1.0-macOS-universal.zip")),
            ("3.0.0", "15.4", ("WorkspaceMenu-arm64", "WorkspaceMenu-3.0.0-macOS15.4-arm64.zip")),
            ("3.0.0-beta.2", "15.4", ("WorkspaceMenu-arm64", "WorkspaceMenu-3.0.0-beta.2-macOS15.4-arm64.zip")),
            ("3.4.0", "26.0", ("WorkspaceMenu-arm64", "WorkspaceMenu-3.4.0-macOS26.0-arm64.zip")),
        ]:
            self.assertEqual(release_plan.package(version, minimum), want)

    def test_a_version_never_goes_out_with_the_other_lines_build(self):
        for version, minimum in [("2.1.1", "15.4"), ("2.2.0", "15.4"), ("3.0.0", "14.0"), ("3.0.0", "15.0")]:
            with self.assertRaises(release_plan.Refused, msg=(version, minimum)):
                release_plan.package(version, minimum)

    def test_odd_versions(self):
        for version in ["3.0", "3.0.0-beta", "3.0.0-beta.0", "3.0.0-rc.1", "3.0.0beta1", "v3.0.0", "03.0.0", ""]:
            with self.assertRaises(release_plan.Refused, msg=version):
                release_plan.parse(version)

    def test_the_repository_is_a_state_that_can_be_built(self):
        """Info.plist: either a 3.x version, or a 2.x one that is already out with the 3.0 minimum."""
        text = (project / PLIST).read_text(encoding="utf-8")
        version = prepare_release.plist_value(text, "CFBundleShortVersionString")
        self.assertEqual(prepare_release.plist_value(text, "LSMinimumSystemVersion"), "15.4")
        if version.startswith("2."):
            self.assertIn(f"### v{version}\n", (project / "CHANGELOG.md").read_text(encoding="utf-8"))


def published(*items, latest=None):
    """("v3.0.0", "pre") is a pre-release, "v2.1.0" a normal release."""
    rows = [(i, False) if isinstance(i, str) else (i[0], True) for i in items]
    return [{"tagName": t, "isDraft": False, "isPrerelease": pre, "isLatest": t == latest} for t, pre in rows]


class Marks(unittest.TestCase):
    """Which marks a release gets. Together with the ZIP's name they decide who is offered it."""
    pre, plain, latest = "--prerelease --latest=false", "--prerelease=false --latest=false", "--latest"

    def check(self, version, releases, flags, homebrew):
        how = release_plan.marks(version, releases)
        self.assertEqual((how["flags"], how["homebrew"]), (flags, homebrew), version)
        return how["note"]

    def test_before_3_0(self):
        now = published("v2.1.0", latest="v2.1.0")
        self.check("2.1.1", now, self.latest, True)
        self.check("2.2.0", now, self.latest, True)
        self.check("3.0.0-beta.1", now, self.pre, False)

    def test_3_0_starts_as_a_pre_release(self):
        betas = published(("v3.0.0-beta.2", "pre"), ("v3.0.0-beta.1", "pre"), "v2.1.1", latest="v2.1.1")
        self.check("3.0.0", betas, self.pre, False)
        # A fix before anybody promoted 3.0 must not slip out either.
        out = published(("v3.0.0", "pre"), "v2.1.1", latest="v2.1.1")
        self.check("3.0.1", out, self.pre, False)
        self.check("2.1.2", out, self.latest, True)

    def test_after_the_owner_promoted_3_0(self):
        out = published("v3.0.0", "v2.1.1", latest="v2.1.1")
        self.check("3.0.1", out, self.plain, True)
        self.check("2.1.2", out, self.latest, True)
        self.check("3.1.0-beta.1", out, self.pre, False)

    def test_a_beta_without_its_mark_is_not_a_promotion(self):
        """Somebody edits the notes of a beta on the website and clears the box."""
        out = published("v3.0.0-beta.2", ("v3.0.0-beta.1", "pre"), "v2.1.1", latest="v2.1.1")
        self.check("3.0.0", out, self.pre, False)
        self.check("3.0.0-beta.3", out, self.pre, False)

    def test_latest_comes_back_to_version_2(self):
        """2.1.2 was withdrawn after the promotion, and GitHub picked 3.0.0. Copies up to 2.1.0 offer it on every Mac
        until the next 2.x takes the mark back."""
        out = published("v3.0.0", ("v2.1.2", "pre"), "v2.1.1", latest="v3.0.0")
        self.assertIn("moves from v3.0.0 to v2.1.3", self.check("2.1.3", out, self.latest, True))
        self.assertIn("stays on v3.0.0", self.check("3.0.1", out, self.plain, True))

    def test_an_older_version_that_comes_late(self):
        out = published("v3.1.0", "v3.0.0", "v2.1.3", "v2.1.1", latest="v2.1.3")
        note = self.check("2.1.2", out, "--latest=false", False)
        self.assertEqual(note, "Latest stays on v2.1.3. 2.1.2 is not the newest 2.x.")
        self.check("3.0.2", out, self.plain, False)
        self.check("2.1.3", out, self.latest, True)  # itself, when only its tap PR is missing
        self.check("3.1.0", out, self.plain, True)

    def test_drafts_do_not_count(self):
        draft = published("v3.0.0", "v2.1.1", latest="v2.1.1")
        draft[0]["isDraft"] = True
        self.check("3.0.1", draft, self.pre, False)

    def test_every_2x_release_stays_as_it_was_until_the_mark_moves(self):
        """The old workflow always said --latest and always opened the tap PR."""
        for others in [[], [("v3.0.0-beta.1", "pre")], [("v3.0.0", "pre")], ["v3.0.0"], ["v3.1.0", "v3.0.0"]]:
            self.check("2.9.9", published(*others, "v2.1.0", latest="v2.1.0"), self.latest, True)


class Workflow(unittest.TestCase):
    """release.yml, run step by step."""

    def setUp(self):
        self.hub = Hub(self)

    def nothing(self, result):
        found, code, text = result
        self.assertEqual((found, code), ([], 0), text)

    def test_only_these_branches_start_it(self):
        text = RELEASE_YML.read_text(encoding="utf-8")
        self.assertIn("    branches: [main, 'release/2.x']\n", text)
        self.assertIn("github.event.workflow_run.event == 'push'", text)
        self.assertNotIn("next]", text)
        # Main's workflow today follows main alone; a tag or a push to next does not start it.
        self.assertIn("    branches: [main]\n", (OLD / "release.yml").read_text(encoding="utf-8"))

    def test_2x_release_from_main_is_what_it_was(self):
        """Side by side: the old and the new check job find the same commit, the old and the new release job
        make the same calls, upload the same files and change the cask in the same way."""
        sha = self.hub.release_pr("patch")
        old, code, _ = self.hub.old_find()
        self.assertEqual(code, 0)
        found, code, text = self.hub.find()
        self.assertEqual((len(found), code), (1, 0), text)
        self.assertEqual({k: found[0][k] for k in ("sha", "version", "tag", "run")},
                         {k: old[k] for k in ("sha", "version", "tag", "run")})
        self.assertEqual((found[0]["sha"], found[0]["tag"]), (sha, "v2.1.1"))

        def without_paths(lines):
            return [re.sub(r"`\w{64}`", "SHA", re.sub(r" /\S+/", " ", l)) for l in lines if not l.startswith("release list")]
        results = []
        for yml in (OLD / "release.yml", RELEASE_YML):
            hub = Hub(self)
            hub.release_pr("patch")
            hub.clear_log()
            entry = {**hub.find()[0][0]}
            hub.clear_log()
            hub.publish(entry, yml)
            results.append((without_paths(hub.log()), hub.assets("v2.1.1"), hub.release("v2.1.1")["body"],
                            hub.release("v2.1.1")["isLatest"], hub.tap_cask("2.1.1").replace(
                                re.search(r'sha256 "(\w+)"', hub.tap_cask("2.1.1"))[1], "SHA")))
        normal = [re.sub(r"tmp\.\w+", "TMP", "\n".join(r[0])) for r in results]
        self.assertEqual(normal[0], normal[1])
        self.assertIn("release edit v2.1.1 -R cliecy/WorkspaceMenu --draft=false --latest", normal[1])
        self.assertEqual(results[0][1:], results[1][1:])
        self.assertTrue(results[1][3])

    def test_a_release_pr_merged_with_a_merge_commit(self):
        """CI ran for the merge commit, not for the commit inside it. The old check waited for that one forever."""
        self.hub.git("switch", "-q", "-c", "claude/release-2.1.1")
        inside = self.hub.release_pr("patch")
        self.hub.load()["runs"].pop(0)
        self.hub.save()
        self.hub.git("switch", "-q", "main")
        self.hub.git("merge", "-q", "--no-ff", "--no-edit", "claude/release-2.1.1")
        merge = self.hub.push()
        self.assertNotEqual(merge, inside)
        self.assertEqual(self.hub.old_find()[0], {})
        self.assertEqual([r["sha"] for r in self.hub.find()[0]], [merge])

    def test_waiting_and_failing_ci_as_before(self):
        for ci, by_hand, code in [("running", False, 0), ("failure", False, 1), ("running", True, 0)]:
            hub = Hub(self)
            text = (hub.clone / "CHANGELOG.md").read_text(encoding="utf-8")
            hub.write("CHANGELOG.md", text.replace("v2.1.0", "v2.1.1"))
            hub.write(PLIST, set_plist((hub.clone / PLIST).read_text(encoding="utf-8"), "2.1.1"))
            hub.commit("Release 2.1.1", ci=ci)
            old, old_code, _ = hub.old_find(by_hand)
            found, new_code, text = hub.find(by_hand)
            self.assertEqual((old, old_code), ({}, code), (ci, by_hand))
            self.assertEqual((found, new_code), ([], code), text)
        # No run at all: wait after a push, complain by hand.
        hub.load()["runs"].clear()
        hub.save()
        self.assertEqual((hub.old_find()[1], hub.find()[1]), (0, 0))
        self.assertEqual((hub.old_find(True)[1], hub.find(True)[1]), (1, 1))

    def test_next_and_betas_never_reach_it(self):
        self.hub.start_next()
        self.hub.publish_by_hand("v3.0.0-beta.1", prerelease=True, sha="next")
        self.nothing(self.hub.find())
        self.assertEqual(self.hub.old_find()[0], {})

    def test_next_merged_into_main_does_not_publish_3_0(self):
        """In every order of the last steps before the merge."""
        def released(hub):
            hub.start_next()
            hub.release_pr("patch")
            hub.publish_by_hand("v2.1.1", latest=True)

        def synced(hub):
            released(hub)
            hub.sync_next()

        for name, before in [("only the minimum changed", lambda hub: hub.start_next()),
                             ("a 2.x release synced into next first", synced)]:
            hub = Hub(self)
            before(hub)
            tags = hub.tags()
            merge = hub.merge_next()
            self.assertEqual(release_plan.package("3.0.0", "15.4")[0], "WorkspaceMenu-arm64")
            for by_hand in (False, True):
                found, code, text = hub.find(by_hand)
                self.assertEqual((found, code), ([], 0), (name, text))
                self.assertIn("already published. Nothing to release", text)
            # Nor does anything that lands on main afterwards.
            hub.write("docs/x.md", "x")
            hub.commit("Docs")
            self.nothing(hub.find())
            self.assertEqual(hub.tags(), tags, name)
            self.assertTrue(merge)

    def test_an_unpublished_2x_release_under_the_merge_is_refused(self):
        """The trap: 2.1.1 is bumped, its release failed, and then next arrives. The old check would have taken a
        commit of next, whose CI passed, and published 3.0 code as 2.1.1."""
        self.hub.start_next()
        self.hub.git("switch", "-q", "next")
        self.hub.write("scripts/prepare_release.py", (OLD / "prepare_release.py").read_text(encoding="utf-8"))
        self.hub.commit("With the old release tools")
        self.hub.git("switch", "-q", "main")
        self.hub.release_pr("patch")
        self.hub.sync_next()
        merge = self.hub.merge_next()
        old, _, text = self.hub.old_find()
        self.assertEqual(old.get("tag"), "v2.1.1", text)  # what it would have done
        self.assertNotEqual(old["sha"], merge)
        found, code, text = self.hub.find()
        self.assertEqual((found, code), ([], 1))
        self.assertIn("This is 3.0 code", text)

    def test_the_maintainer_cannot_release_3_0_as_2x(self):
        self.hub.start_next()
        self.hub.merge_next()
        for bump in ("patch", "minor"):
            with self.assertRaisesRegex(AssertionError, "the next version here is 3.0.0"):
                self.hub.release_pr(bump)

    def three(self):
        """3.0.0 released from main, with release/2.x cut off before the merge."""
        self.hub.git("branch", "release/2.x", "main")
        self.hub.git("push", "-q", "origin", "release/2.x")
        self.hub.start_next()
        self.hub.merge_next()
        sha = self.hub.release_pr("major")
        self.assertFalse((self.hub.clone / "CHANGELOG-3.0.md").exists())
        found, code, text = self.hub.find()
        self.assertEqual((len(found), code), (1, 0), text)
        self.assertEqual({k: found[0][k] for k in ("sha", "tag", "branch", "artifact", "zip")},
                         {"sha": sha, "tag": "v3.0.0", "branch": "main", "artifact": "WorkspaceMenu-arm64",
                          "zip": "WorkspaceMenu-3.0.0-macOS15.4-arm64.zip"})
        return found[0]

    def test_3_0_0_is_a_pre_release_without_a_tap_pr(self):
        entry = self.three()
        self.hub.publish(entry)
        release = self.hub.release("v3.0.0")
        self.assertEqual((release["isDraft"], release["isPrerelease"], release["isLatest"]), (False, True, False))
        self.assertTrue(self.hub.release("v2.1.0")["isLatest"])
        self.assertEqual(self.hub.assets("v3.0.0"), [entry["zip"], entry["zip"] + ".sha256"])
        self.assertIn("- Windows glide.\n\n- A fix.", release["body"])
        self.assertIsNone(self.hub.tap_cask("3.0.0"))
        self.nothing(self.hub.find())

    def test_2x_goes_on_from_its_own_branch(self):
        self.hub.publish(self.three())
        self.hub.git("switch", "-q", "release/2.x")
        sha = self.hub.release_pr("patch")
        found, code, text = self.hub.find()
        self.assertEqual((len(found), code), (1, 0), text)
        self.assertEqual((found[0]["sha"], found[0]["branch"], found[0]["zip"]),
                         (sha, "release/2.x", "WorkspaceMenu-2.1.1-macOS-universal.zip"))
        folder = self.hub.publish(found[0])
        self.assertEqual((folder / "work/scripts/package.sh").read_text(), "2.x\n")
        self.assertEqual(self.hub.assets("v2.1.1"), [found[0]["zip"], found[0]["zip"] + ".sha256"])
        self.assertTrue(self.hub.release("v2.1.1")["isLatest"])
        self.assertIn("macOS 14 or later on Apple silicon or Intel", self.hub.release("v2.1.1")["body"])
        text = self.hub.tap_cask("2.1.1")
        self.assertIn('version "2.1.1"', text)
        self.assertNotIn("on_arm", text)

    def test_both_lines_at_once(self):
        """One entry each, and a mistake on one line does not hold up the other."""
        self.three()
        self.hub.git("switch", "-q", "release/2.x")
        self.hub.release_pr("patch")
        found, code, text = self.hub.find()
        self.assertEqual(([r["tag"] for r in found], code), (["v3.0.0", "v2.1.1"], 0), text)
        self.hub.write(PLIST, set_plist((self.hub.clone / PLIST).read_text(encoding="utf-8"), "2.1.2", "15.4"))
        self.hub.commit("Wrong minimum on release/2.x")
        found, code, text = self.hub.find()
        self.assertEqual(([r["tag"] for r in found], code), (["v3.0.0"], 0))
        self.assertIn("::error::", text)

    def test_a_beta_version_that_was_merged_is_refused(self):
        self.hub.start_next()
        self.hub.git("switch", "-q", "next")
        self.hub.write(PLIST, set_plist((self.hub.clone / PLIST).read_text(encoding="utf-8"), "3.0.0-beta.1"))
        self.hub.commit("Bump")
        self.hub.merge_next()
        found, code, text = self.hub.find()
        self.assertEqual((found, code), ([], 1))
        self.assertIn("A beta is tagged", text)


class OnTheMac(unittest.TestCase):
    """scripts/release.sh: test versions, promotion, and releases when the workflow cannot run."""

    def setUp(self):
        self.hub = Hub(self)

    def no_writes(self, done, tags=1):
        self.assertEqual([l for l in self.hub.log() if WRITES.match(l)], [], done.stdout + done.stderr)
        self.assertEqual(self.hub.tags(), tags)

    def test_beta(self):
        self.hub.start_next()
        tip = self.hub.git("rev-parse", "next")
        dry = self.hub.release_sh("--dry-run", "v3.0.0-beta.1")
        self.assertEqual(dry.returncode, 0, dry.stderr)
        self.assertIn("WorkspaceMenu-3.0.0-beta.1-macOS15.4-arm64.zip, published with --prerelease --latest=false, "
                      "Homebrew: no", dry.stdout)
        self.no_writes(dry)

        self.hub.run_ci("v3.0.0-beta.1", tip)
        done = self.hub.release_sh("v3.0.0-beta.1")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        release = self.hub.release("v3.0.0-beta.1")
        self.assertEqual((release["isDraft"], release["isPrerelease"], release["isLatest"]), (False, True, False))
        self.assertTrue(self.hub.release("v2.1.0")["isLatest"])
        self.assertEqual(self.hub.assets("v3.0.0-beta.1"), ["WorkspaceMenu-3.0.0-beta.1-macOS15.4-arm64.zip",
                                                            "WorkspaceMenu-3.0.0-beta.1-macOS15.4-arm64.zip.sha256"])
        self.assertEqual(self.hub.git("ls-remote", "origin", "refs/tags/v3.0.0-beta.1").split()[0], tip)
        self.assertIn("- Windows glide.", release["body"])
        self.assertIn("- 窗口会滑动。", release["body"])
        log = "\n".join(self.hub.log())
        self.assertIn("--draft --prerelease", log)
        self.assertIn("release edit v3.0.0-beta.1 -R cliecy/WorkspaceMenu --draft=false --prerelease --latest=false", log)
        self.assertNotIn("repo clone", log)
        self.assertNotIn("pr create", log)
        # next did not change, so the Release workflow has nothing to find now or after the merge.
        self.assertEqual(self.hub.git("rev-parse", "origin/next"), tip)
        self.assertEqual(self.hub.old_find()[0], {})
        self.hub.merge_next()
        self.assertEqual(self.hub.find()[:2], ([], 0))

    def test_beta_refused(self):
        def tip_is_red():
            self.hub.start_next()
            self.hub.git("switch", "-q", "next")
            self.hub.commit("Red", ci="failure")

        for prepare, tag, reason in [
            (lambda: None, "v3.0.0-beta.1", "version 3 needs macOS 15.4"),  # no next yet, main is 2.x
            (tip_is_red, "v3.0.0-beta.1", "has not passed (failure)"),
            (lambda: self.hub.start_next(), "v2.2.0-beta.1", "Version 2 gets fixes only"),
            (lambda: (self.hub.start_next(), self.hub.git("tag", "v3.0.0"), self.hub.git("push", "-q", "origin", "v3.0.0")),
             "v3.0.0-beta.4", "v3.0.0 is already out"),
        ]:
            self.hub = Hub(self)
            prepare()
            tags = self.hub.tags()
            done = self.hub.release_sh(tag)
            self.assertNotEqual(done.returncode, 0, tag)
            self.assertIn(reason, done.stderr)
            self.no_writes(done, tags)

    def test_a_beta_needs_notes(self):
        self.hub.start_next()
        self.hub.git("switch", "-q", "next")
        self.hub.write("CHANGELOG-3.0.md", "### Unreleased\n\n### 未发布\n")
        self.hub.commit("No notes")
        done = self.hub.release_sh("v3.0.0-beta.1")
        self.assertIn("need entries before a test version", done.stderr)
        self.no_writes(done)

    def test_answering_no_changes_nothing(self):
        self.hub.start_next()
        done = self.hub.release_sh("v3.0.0-beta.1", answers="n\n")
        self.assertEqual(done.returncode, 1)
        self.no_writes(done)

    def test_the_2x_script_does_not_know_betas(self):
        self.hub.start_next()
        done = self.hub.release_sh("v3.0.0-beta.1", script=OLD / "release.sh")
        self.assertEqual(done.returncode, 2)
        self.no_writes(done)

    @unittest.skipUnless(shutil.which("plutil"), "the old script needs macOS")
    def test_2x_release_is_what_it_was(self):
        results = []
        for script in (OLD / "release.sh", project / "scripts/release.sh"):
            hub = Hub(self)
            sha = hub.release_pr("patch")
            hub.run_ci("v2.1.1", sha)
            hub.clear_log()
            done = hub.release_sh("v2.1.1", script=script)
            self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
            release = hub.release("v2.1.1")
            text = hub.tap_cask("2.1.1")
            log = [re.sub(r"/\S+/(tmp\.\w+)?", "", l) for l in map(the_pr, hub.log()) if WRITES.match(l)]
            log = [re.sub(r"`\w{64}`", "SHA", l) for l in log]
            results.append((log, release["body"], release["isLatest"], release["isPrerelease"], hub.assets("v2.1.1"),
                            hub.git("ls-remote", "origin", "refs/tags/v2.1.1").split()[0] == sha,
                            text.replace(re.search(r'sha256 "(\w+)"', text)[1], "SHA"), hub.load()["tap_prs"]))
        self.assertEqual(results[0], results[1])
        self.assertEqual((results[1][2], results[1][3], results[1][5]), (True, False, True))
        self.assertEqual(results[1][7], ["workspacemenu-2.1.1"])

    def test_promote(self):
        """The one switch: updated copies of 2.x and Homebrew offer 3.0 from here on, Latest stays on 2.x."""
        self.hub.git("branch", "release/2.x", "main")
        self.hub.git("push", "-q", "origin", "release/2.x")
        self.hub.start_next()
        self.hub.merge_next()
        self.hub.release_pr("major")
        self.hub.publish(self.hub.find()[0][0])
        self.hub.clear_log()
        dry = self.hub.release_sh("--dry-run", "--promote", "v3.0.0")
        self.assertEqual(dry.returncode, 0, dry.stderr)
        self.no_writes(dry, tags=2)
        done = self.hub.release_sh("--promote", "v3.0.0")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        release = self.hub.release("v3.0.0")
        self.assertEqual((release["isPrerelease"], release["isLatest"]), (False, False))
        self.assertTrue(self.hub.release("v2.1.0")["isLatest"])
        text = self.hub.tap_cask("3.0.0")
        self.assertIn('if MacOS.full_version >= "15.4"\n      version "3.0.0"', text)
        self.assertEqual(text.count('version "2.1.0"'), 2)
        self.assertEqual(self.hub.load()["tap_prs"], ["workspacemenu-3.0.0"])
        # A second time everything is there already.
        self.hub.clear_log()
        again = self.hub.release_sh("--promote", "v3.0.0")
        self.assertEqual(again.returncode, 0, again.stdout + again.stderr)
        self.assertIn("promoted already", again.stdout)
        self.assertEqual([l for l in self.hub.log() if WRITES.match(l) and not l.startswith("repo clone")], [])
        self.assertEqual(self.hub.load()["tap_prs"], ["workspacemenu-3.0.0"])

    def test_only_a_finished_3x_is_promoted(self):
        self.hub.start_next()
        self.hub.publish_by_hand("v3.0.0-beta.1", prerelease=True, sha="next")
        for tag in ("v3.0.0-beta.1", "v2.1.0"):
            done = self.hub.release_sh("--promote", tag)
            self.assertIn("Only a finished 3.x version", done.stderr)
            self.no_writes(done, tags=2)


class Cask(unittest.TestCase):
    old = (OLD / "workspacemenu.rb").read_text(encoding="utf-8")
    zip3 = "WorkspaceMenu-3.0.0-macOS15.4-arm64.zip"

    def test_2x_is_the_edit_it_was(self):
        """The old workflow used sed. Same result, to the byte."""
        line = next(l for l in (OLD / "release.yml").read_text(encoding="utf-8").splitlines() if "sed -i ''" in l)
        path = Path(tempfile.mkdtemp()) / "workspacemenu.rb"
        self.addCleanup(shutil.rmtree, path.parent)
        path.write_text(self.old, encoding="utf-8")
        script = line.strip().replace("sed -i ''", "sed -i.bak").replace("Casks/workspacemenu.rb", str(path))
        done = workflow.run(script, project, {"VERSION": "2.1.1", "sha256": SHA_A})
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertNotEqual(path.read_text(encoding="utf-8"), self.old)
        self.assertEqual(cask.update(self.old, "2.1.1", SHA_A, "WorkspaceMenu-2.1.1-macOS-universal.zip"),
                         path.read_text(encoding="utf-8"))

    def test_two_versions(self):
        both = cask.update(self.old, "3.0.0", SHA_A, self.zip3)
        self.assertEqual(cask.ENTRY.findall(both)[0][1:], ("3.0.0", SHA_A))
        self.assertEqual([v for _, v, _ in cask.ENTRY.findall(both)], ["3.0.0", "2.1.0", "2.1.0"])
        self.assertEqual(both.count("-macOS-universal.zip"), 2)
        self.assertEqual(both.count("-macOS15.4-arm64.zip"), 1)
        # Homebrew's audit compares each app's minimum macOS with the one its own version declares.
        self.assertEqual(re.findall(r"^( *)depends_on macos: (.+)$", both, re.M),
                         [(" " * 6, ":sequoia"), (" " * 6, ":sonoma"), (" " * 4, ":sonoma")])
        # And the version with the newest tag, which must be one of the same line.
        self.assertIn("\n  livecheck do\n    url :url\n    regex(/^v?(#{version.major}(?:\\.\\d+)+)$/i)\n  end\n", both)
        rest = both.split('  name "WorkspaceMenu"')[1]
        self.assertEqual(rest.replace(cask.LIVECHECK, ""),
                         self.old.split('  name "WorkspaceMenu"')[1].replace("  depends_on macos: :sonoma\n\n", ""))
        # A cask that got its livecheck earlier keeps that one.
        early = self.old.replace('/WorkspaceMenu"\n', '/WorkspaceMenu"\n' + cask.LIVECHECK)
        self.assertNotEqual(early, self.old)
        self.assertEqual(cask.update(early, "3.0.0", SHA_A, self.zip3), both)
        # From here on each line touches only its own entries.
        two = cask.update(both, "2.1.1", SHA_B, "WorkspaceMenu-2.1.1-macOS-universal.zip")
        self.assertEqual([e[1:] for e in cask.ENTRY.findall(two)],
                         [("3.0.0", SHA_A), ("2.1.1", SHA_B), ("2.1.1", SHA_B)])
        three = cask.update(two, "3.0.1", SHA_C, self.zip3.replace("3.0.0", "3.0.1"))
        self.assertEqual([e[1:] for e in cask.ENTRY.findall(three)],
                         [("3.0.1", SHA_C), ("2.1.1", SHA_B), ("2.1.1", SHA_B)])

    def test_refused(self):
        both = cask.update(self.old, "3.0.0", SHA_A, self.zip3)
        for text, version, zip_name in [
            (self.old, "3.0.0-beta.1", "WorkspaceMenu-3.0.0-beta.1-macOS15.4-arm64.zip"),
            (self.old, "2.0.9", "WorkspaceMenu-2.0.9-macOS-universal.zip"),
            (self.old, "3.0.0", "WorkspaceMenu-3.0.0-macOS-universal.zip"),
            (both, "3.1.0", "WorkspaceMenu-3.1.0-macOS26.0-arm64.zip"),  # the cask still says 15.4
        ]:
            with self.assertRaises(SystemExit, msg=version):
                cask.update(text, version, SHA_B, zip_name)


class Notes(unittest.TestCase):
    def folder(self, version, minimum, changelog_3=None):
        root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, root)
        (root / "WorkspaceMenu").mkdir()
        text = (project / PLIST).read_text(encoding="utf-8")
        (root / PLIST).write_text(set_plist(text, version, minimum), encoding="utf-8")
        (root / "CHANGELOG.md").write_text(
            f"## English\n\n### Unreleased\n\n- Later.\n\n### v{version}\n\n- New.\n\n"
            f"## 简体中文\n\n### 未发布\n\n- 以后。\n\n### v{version}\n\n- 新。\n", encoding="utf-8")
        if changelog_3:
            (root / "CHANGELOG-3.0.md").write_text(changelog_3, encoding="utf-8")
        return root

    def test_2x_notes_are_what_they_were(self):
        root = self.folder("2.1.1", "14.0")
        old = subprocess.run([sys.executable, "-B", str(OLD / "prepare_release.py"), "--root", str(root), "notes", "2.1.1"],
                             capture_output=True, text=True, check=True).stdout
        self.assertEqual(prepare_release.notes(root, "2.1.1"), old)

    def test_3x_notes(self):
        text = prepare_release.notes(self.folder("3.0.0", "15.4"), "3.0.0")
        self.assertLess(text.index("stay on version 2"), text.index("- New."))
        self.assertIn("Requires macOS 15.4 or later on Apple silicon.", text)
        self.assertIn("需要 macOS 15.4 或更高版本和 Apple 芯片。", text)
        self.assertIn("WorkspaceMenu-3.0.0-macOS15.4-arm64.zip.sha256", text)
        self.assertNotIn("universal", text)
        self.assertNotIn("通用版", text)

    def test_only_3_0_0_says_what_is_hardly_tried(self):
        for version, said in [("3.0.0", True), ("3.0.1", False), ("3.1.0", False)]:
            text = prepare_release.notes(self.folder(version, "15.4"), version)
            for part in ["have hardly been used on a real Mac", "还几乎没有在真实的 Mac 上用过"]:
                self.assertEqual(part in text, said, version)

    def test_beta_notes(self):
        text = prepare_release.notes(self.folder("2.1.0", "15.4", CHANGELOG_3), "3.0.0-beta.1")
        self.assertIn("tells you about the next test version and about 3.0.0", text)
        self.assertIn("会告诉你下一个测试版和 3.0.0 正式版", text)
        self.assertIn("WorkspaceMenu-3.0.0-beta.1-macOS15.4-arm64.zip.sha256", text)
        for part in ["- Windows glide.", "- 窗口会滑动。", "test version", "测试版", "not notarized", "未经 Apple 公证"]:
            self.assertIn(part, text)
        self.assertNotIn("- Later.", text)


class Build(unittest.TestCase):
    """build.sh, bundle.sh and sign-package.sh agree on the version of a test build."""

    def test_only_test_versions_can_be_set(self):
        for version in ["3.0.0", "2.1.1", "3.0.0-beta", "3.0.0-beta.0", "x"]:
            done = workflow.run("bash scripts/build.sh native", project,
                                {"WORKSPACEMENU_VERSION": version, "SWIFT_EXECUTABLE": "/usr/bin/false"})
            self.assertEqual(done.returncode, 2, version)
            self.assertIn("is for test versions", done.stderr)

    def test_only_the_version_line_changes(self):
        """The same sed in bundle.sh, which writes the app's Info.plist, and in sign-package.sh, which checks it."""
        found = [re.search(r'sed "(s\|<string>\$source_version.*?)"', (project / "scripts" / name).read_text())
                 for name in ("bundle.sh", "sign-package.sh")]
        self.assertTrue(all(found))
        self.assertEqual(found[0][1], found[1][1])
        text = (project / PLIST).read_text(encoding="utf-8")
        source = prepare_release.plist_value(text, "CFBundleShortVersionString")
        for version in (source, "3.0.0-beta.1"):
            done = workflow.run(f'sed "{found[0][1]}" {PLIST}', project, {"source_version": source, "version": version})
            self.assertEqual(done.stdout, set_plist(text, version))

    def test_ci_takes_the_version_from_a_beta_tag_only(self):
        script = workflow.step(project / ".github/workflows/ci.yml", "Package app")
        script = script[script.index("case "):script.index("make package")] + 'echo "${WORKSPACEMENU_VERSION:-none}"\n'
        for ref, want in [("refs/tags/v3.0.0-beta.2", "3.0.0-beta.2"), ("refs/tags/v2.1.1", "none"),
                          ("refs/heads/next", "none"), ("refs/heads/v3.0.0-beta.2", "none"), ("refs/pull/7/merge", "none")]:
            done = workflow.run(script, project, {"GITHUB_REF": ref, "WORKSPACEMENU_VERSION": ""})
            self.assertEqual(done.stdout.strip(), want, ref)

    def test_ci_runs_for_next_and_on_macos_15(self):
        text = (project / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        # Without release/2.x here, no fix of version 2 could be released once that branch is cut.
        self.assertIn("    branches: [main, next, 'release/2.x']\n", text)
        self.assertEqual(text.count("runs-on: macos-15\n"), 2)
        self.assertIn("name: WorkspaceMenu-arm64\n", text)


if __name__ == "__main__":
    unittest.main()
