# Maintaining WorkspaceMenu

Rules for agents that maintain this repository. [CONTRIBUTING.md](CONTRIBUTING.md) has the toolchain and manual test checklists. [Vendor/AeroSpace/UPSTREAM.md](Vendor/AeroSpace/UPSTREAM.md) records the embedded AeroSpace engine.

The maintainers are [cliecy](https://github.com/cliecy) (the repository owner) and [ThetaOmega01](https://github.com/ThetaOmega01), listed in [.github/MAINTAINERS](.github/MAINTAINERS). They have equal authority: wherever this file says "the owner", either maintainer can decide. A PR or issue from anyone else is external.

The owner's standing instructions are:

- Release a small version once upstream changes add up to one, and always write the changes up properly.
- When people raise something in an issue or PR, merge what should be merged, ask the owner about anything uncertain, and reply where a reply is due.
- Release as soon as there is enough for a release. Don't wait a long time between releases.

## Never do these

- Never run the WorkspaceMenu or AeroSpace programs. This includes `make run`, `make install`, `open build/WorkspaceMenu.app`, `build/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu` and the bundled `aerospace` CLI. The owner uses WorkspaceMenu as their live window manager, and a second engine instance takes over their windows. Leave the manual checks in CONTRIBUTING.md to the owner.
- Never rewrite the history of `main` or force-push it. Never force-push a branch someone else owns.
- Never change [LICENSE](LICENSE), [Vendor/AeroSpace/LICENSE.txt](Vendor/AeroSpace/LICENSE.txt) or the [dependency notices](Vendor/AeroSpace/legal/third-party-license/).
- Never delete, rename, transfer or archive the repository, and never change whether it is public or private.

## Build and test

Run these from the repository root. Use the Swift version in [.swift-version](.swift-version). If the default `swift` points to another toolchain, set `SWIFT_EXECUTABLE`.

```sh
bash scripts/build.sh native   # same as `make build`: integrated app + CLI in build/WorkspaceMenu.app, then scripts/check-app.sh
make test                      # scripts/test.sh
```

`make test` runs the following, in this order:

1. `plutil -lint WorkspaceMenu/Info.plist`.
2. Host tests. `swiftc -D TESTING` compiles `WorkspaceMenu/*.swift` with `tests/*.swift` into `build/test-menu`, then runs that binary. It uses a mock engine and never starts the window manager.
3. Engine tests. `swift test --scratch-path build/swiftpm-test` runs `Vendor/AeroSpace/Sources/AppBundleTests` (about 546 tests). They don't need Accessibility access or a running window manager.
4. Handoff checks. `tests/handoff/check.sh` checks the optional `integrations/aerospace-menu.patch` bridge against mocks.
5. Python tests. `python3 -B -m unittest discover -s tests` covers the cheatsheet, examples and position script.
6. Karabiner lint of `examples/karabiner/workspace.json`, if `karabiner_cli` is installed.

Every PR needs both `bash scripts/build.sh native` and `make test` to pass locally. Changes under `Vendor/AeroSpace` especially need both, because the host tests don't compile the engine. CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs `make test` and `make package` on macOS for every push to `main`, every `v*` tag and every pull request, once per change (branch pushes alone do not run it, and a new push to a pull request cancels its older run). On the 3.0 line it also runs for pushes to `next`, runs the tests on macOS 15 as well, and checks there that the packaged app starts. A pull request that only changes docs, Markdown, `.github/` (except `ci.yml`) or the review and release scripts runs the Python tests on Linux instead; its `test-and-package` check still reports.

## The 3.0 line (`next`)

`main` is 2.x: fixes only, released as described under "Releases". 3.0 is built on the branch `next` and on `claude/3.0-*` branches that go into it. Until the owner merges `next` into `main`, these rules hold for every pull request into `next` or into a `claude/3.0-*` branch:

- **Leave `CHANGELOG.md` alone.** It is the 2.x file. Notes for 3.0 collect in `CHANGELOG-3.0.md` on `next`, in both languages.
- **Only the integrator edits `Vendor/AeroSpace/UPSTREAM.md`, `CHANGELOG-3.0.md` and `Package.swift`.** Many pull requests into `next` are open at once and would conflict there. Put your lines for these files into the pull request description. The integrator is whoever maintains `claude/3.0-integration`.
- **Merge with a real merge commit, never a squash or a rebase.** The integrator does this. A squash would bring the same conflicts back at every sync with `main`.
- **Fixes go to `main` first.** They reach `next` through a sync pull request from `main`, or from a `claude/3.0-sync…` branch when there are conflicts to resolve.
- **Never change the version or the build number in `Info.plist` on `next`.** The version there stays one that is already published, so merging `next` into `main` publishes nothing by itself. A build of this line calls itself 3.0.0 all the same (`scripts/version.sh`), so it is never offered a 2.x as an update. Nothing is released from `next` either: release PRs go into `main`.
- **The hourly maintainer leaves `next` alone.** It does not review, label, merge, sync or release anything on `next` or on a `claude/3.0-*` branch, never changes the base branch of such a pull request, and never opens or merges the pull request from `next` into `main`.
- Everything else in this file still applies, including the menu bar budget and the protected files. `Vendor/Defi/LICENSE`, `scripts/release_plan.py`, `scripts/cask.py` and `scripts/tap.sh` are protected too.

The PR checks know these rules by the base branch. A pull request that passes gets the label `ready-for-next`, never `ready-to-merge`. One that would bring a 3.0 branch into any other branch gets `needs-owner`.

## Upstream sync (nikitabobko/AeroSpace)

[Vendor/AeroSpace/UPSTREAM.md](Vendor/AeroSpace/UPSTREAM.md) is the only record of the upstream base and our local patches. Read it before touching `Vendor/AeroSpace`, and update it in the same PR as every sync or engine patch (on the 3.0 line the integrator does that). Don't keep a second copy of that information anywhere else, this file included.

### Check whether upstream moved

The last reviewed upstream point is `fa7f7c087344477ddf13810760977c7b93fccb6b` (main, 2026-12-24). The latest upstream release at that point was `v0.23.0-Beta`, which is the same commit. When you review further, update this SHA here.

```sh
gh api repos/nikitabobko/AeroSpace/compare/fa7f7c087344477ddf13810760977c7b93fccb6b...main \
  --jq '.ahead_by, (.commits[] | .sha[0:10] + " " + (.commit.message | split("\n")[0]))'
gh release list -R nikitabobko/AeroSpace --limit 3 --json tagName,publishedAt
gh pr view 2411 -R nikitabobko/AeroSpace --json state,mergedAt   # our base carries this PR's two commits
```

Sort the new commits into bug fixes, macOS accessibility changes, features, refactors, and config or behaviour changes that users would notice. Sync when they add up to something worth a patch release, as the owner asked. Prefer a release tag over `main` unless a needed fix exists only on `main`.

### Sync procedure

1. Clone upstream outside this repository, for example `git clone https://github.com/nikitabobko/AeroSpace /tmp/aerospace-upstream`.
2. In the clone, rebuild our base exactly as UPSTREAM.md describes: the base commit plus the listed upstream PR commits. Commit our current `Vendor/AeroSpace/Sources` on top of it with `rsync -a --delete <repo>/Vendor/AeroSpace/Sources/ Sources/`. Before you continue, check that `git diff` between the rebuilt base and that commit matches the local patches UPSTREAM.md lists.
3. Merge the target tag into that branch. When resolving conflicts, keep our local patches and adapt upstream code around them. Never drop a patch UPSTREAM.md lists unless the owner agrees.
4. In this repository, branch from the latest `origin/main`, for example `sync/aerospace-<tag>`. Copy the result back with `rsync -a --delete --exclude AeroSpaceApp`. Copy `axDumps`, `LICENSE.txt` and `legal/` too if they changed upstream.
5. Run `bash scripts/build.sh native` and `make test`. Both must pass. Don't run the app.
6. Update UPSTREAM.md: the new base tag, commit and date, any upstream PR commits still carried, and one line for each local patch you added, changed or dropped. Update the reviewed SHA above. Add a CHANGELOG entry.
7. Open a PR that lists the upstream commits, the conflicts and how you resolved them, and the test results.

### Known pending work

The full sync to v0.23.0-Beta happens on the 3.0 line, once #118, #119, #120, #124 and #128 are merged into it. 2.x only takes single fixes; [UPSTREAM.md](Vendor/AeroSpace/UPSTREAM.md) lists them.

A trial merge had conflicts in ten files: `command/CmdEnv.swift`, `command/impl/WorkspaceCommand.swift`, `config/startAtLogin.swift`, `initAppBundle.swift`, `server.swift`, `tree/MacApp.swift`, `tree/MacWindow.swift`, `tree/Workspace.swift`, `util/accessibility.swift` and `util/appBundleUtil.swift`.

These need work by hand, and git marks no conflict for the first three:

- `initTerminationHandler` gets upstream's `willTerminate` observer and its SIGTERM and SIGINT handling. Remove both: the host restores the windows when it quits.
- On 2.x `workspaceMenu/FrameWriter.swift` and `WindowModeEnforceTest.swift`, and on the 3.0 line several files in `workspaceMenu/`, still use `.succ` and `.fail`, which upstream replaced with `.res`.
- Leave out `tree/persisted/persistedWorld.swift`, its test and the calls to it.
- Keep our removal of `tccutil reset`, and leave out upstream's own alert for macOS 27.3: the host's guide (`WorkspaceMenu/Permission.swift`) covers it.

### Talking to upstream

Upstream doesn't accept issues and uses [GitHub Discussions](https://github.com/nikitabobko/AeroSpace/discussions) instead. Before posting anything upstream (a discussion, comment or PR), search the existing discussions, issues and PRs for the same report. Ask the owner before posting.

## Menu bar budget

The menu bar is for what the owner uses every day and what they need to see at a glance: where things are, and adjusting the workspace in front of them. Everything else lives in the Settings window, behind a shortcut, or appears only when something is wrong.

- New features do not go into the menu bar strip or the panel by default. Put them in the Settings window first.
- The strip shows one group of workspaces per display, separated by a divider, and a warning mark only when something needs fixing; paused or connecting dims it. Each workspace shows its number and up to the chosen number of app icons (Settings → Menu bar: off or 1 to 3, default 2), stacked with the app last focused there on top, then "+n". Nothing else: no logo, no labels, no window titles, no new buttons.
- The panel holds at most:
  - a single problem row that appears only when something needs fixing;
  - the overview: each display where it really is, with its workspaces as chips (number, app icons, a small lock when the workspace keeps its layout);
  - the selected workspace: the Keep layout switch with one compact line of all-workspace controls ("Keep layout in all" / 「都保持布局」, "Keep none" / 「都不保持」, "Use this layout" / 「都用这个布局」, "Restore previous" / 「恢复之前」, each only when it would change something), one row of layouts for both states, the same five as in Settings (Free tiling, dimmed while Keep layout is off; Main window; Even split; Grid; Centered main) and "More" (「更多」), which opens in place below with Maximize all, Cascade, custom layouts and Custom… (a More layout in use shows in More's place), one line saying the direction ("Side by side (follows the screen)" / 「左右排（随屏幕方向）」 or "… (fixed)" / 「…（固定）」) with one text button that says what a press does ("Change to stacked" / 「改成上下排」, or "Follow the screen again" / 「改回跟随屏幕」), one line saying that a maximized window covers others ("YouTube Music is maximized and covers 2 windows" / 「YouTube Music 已最大化，盖住了 2 个窗口」 with "Restore" / 「还原」), only while one does, or in its place one line naming the window a person floated ("YouTube is floating" / 「YouTube 在浮动」 with "Return" / 「放回」) or counting several ("Return all" / 「全部放回」), only while the workspace keeps its layout and has some, and its windows as cards (a picture or icon and a name; drag onto a workspace; no buttons on the card, hover only changes the border; a "Floating" (「浮动中」) mark only on a window a person floated while the workspace keeps its layout; a right-click menu, one action per line saying in full what it does: float this window or return to layout with its shortcut, "always open <app> on workspace <n>", with the same actions for VoiceOver), with a picture of each window once the user turns that on. Until then, or until the user declines, one quiet line under the cards, "Show window pictures…" (「显示窗口画面…」), offers it, and only the button it unfolds or the switch in Settings → Menu bar may bring up the system prompt. If pictures are on but macOS doesn't allow them, the line reads "Window pictures need Screen Recording…" (「窗口画面需要「录屏」权限…」) and unfolds the same explanation and button. Pictures are taken once per opening of the panel, stay in memory, are dropped when it closes, and never reach logs or diagnostics;
  - the feedback/undo row, Pause, Settings and Quit.
- No submenus, no "⋯" menus, no tips beyond one caption line. A window card's right-click menu is the one exception: it holds the window's actions so the card stays a picture and a name.
- Panel content stretches to fill its width, with no large blank areas: layout choices, window cards, workspace chips and display boxes share each row evenly (one shared rule, `FillRows`), and the panel's height follows its content.
- Clicking the strip only opens or closes the panel, on the display where the click happened; the panel opens with the workspace visible on that display selected, or, if the user chose it in Settings → Menu bar, with the workspace they clicked. Clicking a workspace or window in the panel, or browsing with the keyboard, only selects details in the panel. Never change the visible workspace on any display, including unfocused displays, while browsing.
- No click in the menu bar (strip or panel) switches workspaces or moves focus, and Return does not either. Switching belongs to shortcuts and mouse buttons. The menu bar holds only what shortcuts can't do: seeing everything at a glance, inspecting window lists, and lasting adjustments.
- To add an item to the strip or the panel, the PR must say why the owner will use it every day, or which existing item it replaces. Ask the owner before merging such a PR.
- Problems (engine offline, Accessibility, display issues, config changed, update available) appear as the single problem row and disappear when fixed. They are not permanent controls.
- A PR that changes how the strip or the panel looks (the `MENU_BAR` files in `scripts/pr_gate.py`, or anything else that changes what they draw) shows it. Run `bash scripts/render-panel.sh --base origin/main` and put the before/after images from `build/render-panel/compare` in the PR description. The script needs macOS. It renders fixed mock workspaces (light mode, with Auto-tile and the strip also in dark mode) and never starts the app or the engine, but it compiles and runs the checked-out app code, so only render code you have read. Say in the PR if a scenario the change affects is not among them. External contributors attach the images in the browser. A maintainer or agent without a browser pushes them to an orphan branch `screenshots/<pr branch>` and link them as `https://github.com/cliecy/WorkspaceMenu/raw/screenshots/<pr branch>/<file>.png`. Keep these branches after the PR is merged or closed: its description links to them.
- The strip's width depends only on the workspaces it shows and, with icons on, how many apps each has up to the chosen cap. Window counts and titles never change it. Always respect the user’s icon count and workspace filters. Never use estimated space or visibility to reduce the strip. If it may be hidden, suggest holding Command and dragging it toward the clock.

## Releases

### Version and semver

- The version lives in [WorkspaceMenu/Info.plist](WorkspaceMenu/Info.plist). Bump `CFBundleShortVersionString` (for example `1.2.0` → `1.2.1`) and increment `CFBundleVersion` by one.
- The maintainers' scheduled Claude Code task picks the version, and a release goes out once its release PR is merged. It picks patch and minor versions only: **a new major version is the owner's decision**, and the PR checks ask for `owner-approved` on a release PR that starts one. Upstream syncs, bug fixes and small improvements get a patch release. New user-facing features get a minor release. Breaking changes to config, CLI or defaults get a major release, and their CHANGELOG lines say what users must change.
- Also update the version shown in `CONTRIBUTING.md` ("Build X locally"), `integrations/README.md` and `docs/design/ui-2.md`. The READMEs show no version. Find them with `git grep -n "<old version>" -- ':!CHANGELOG.md' ':!Vendor'`. Leave the fixed version numbers in `tests/UpdateTests.swift` alone.

### When to release

Release a small version as soon as merged changes are worth one, such as an upstream sync, a user-visible fix or a feature. Don't batch them for weeks. A release needs green CI on `main`.

### How to release

Releases are "bump" style: merging the release PR publishes the release.

1. Open a release PR from `claude/release-X.Y.Z`: `python3 scripts/prepare_release.py prepare --bump patch` (or `minor` or `major`) bumps the version, moves both `Unreleased` sections under the new version and updates the version shown in the docs. Merge it once CI and Merge checks are green. The maintainers' scheduled Claude Code task (see "Scheduled maintainer" below) does this step.
2. When CI passes on `main` for the release commit (the last commit that changed `Info.plist`) and its version is not published yet, the [Release workflow](.github/workflows/release.yml) runs on a macOS runner in the `release` environment. It downloads that CI run's artifact, imports the WorkspaceMenu Release Signing identity into a temporary keychain, runs `scripts/sign-package.sh release` (checks the CI checksum, signs with the pinned identity, packages a fresh ZIP and checksum), deletes the keychain, creates the release as a draft with notes from `scripts/prepare_release.py notes`, tags the release commit `vX.Y.Z`, uploads the signed ZIP and checksum, downloads the files again and compares, publishes it, and opens the `Casks/workspacemenu.rb` PR in cliecy/homebrew-tap when `TAP_TOKEN` is set. It does the same for `release/2.x`; "Two lines" below says what differs for 3.x. PRs merged after the release PR wait for the next release. Because every passing CI run on `main` checks for a release commit that is not published, a release that failed at any step up to the publishing goes on with the next push to `main`, or at once with Actions → Release → Run workflow. If only the tap PR is missing, use **Re-run failed jobs** on that run, or `bash scripts/release.sh vX.Y.Z`. A tag without any release, not even a draft, counts as withdrawn and is only published again by hand. Never publish the raw CI ZIP.
3. If the workflow cannot run (for example the signing secrets are missing), a maintainer with the signing identity runs `bash scripts/release.sh vX.Y.Z` on their Mac instead. It drafts the release, tags the release commit, takes the CI run of it, signs, uploads, asks before publishing and opens the tap PR. Run it again after a failure, its own or the workflow's: it goes on from there. A draft you leave unpublished goes out with the next push to the branch. Use `bash scripts/sign-package.sh local` only for the owner's separate local copy.

The `release` environment holds `RELEASE_P12_BASE64`, `RELEASE_P12_PASSWORD` and the optional `TAP_TOKEN`, and only `main` may use it. Both maintainers hold the signing identity. If the key is missing, restore the original identity; never sign a release with another one. Changes that users notice in a release (defaults, removed settings, macOS caveats) belong in the CHANGELOG lines, because the published notes come from them.

The built-in update checker (`WorkspaceMenu/UpdateChecker.swift`) reads from the ZIP's name what a release needs, and offers nothing with another name. `package()` in `scripts/release_plan.py` is the one place that knows the names. Don't rename the assets.

### Two lines

Version 2 needs macOS 14 on either chip, version 3 needs macOS 15.4 and Apple silicon. `scripts/release_plan.py` holds the rules below and `tests/test_release_lines.py` checks them.

| | Version 2 | Version 3 | Test version |
|---|---|---|---|
| Branch | `main`, later `release/2.x` | `next`, later `main` | `next` |
| ZIP | `WorkspaceMenu-2.1.2-macOS-universal.zip` | `WorkspaceMenu-3.0.0-macOS15.4-arm64.zip` | `WorkspaceMenu-3.0.0-beta.1-macOS15.4-arm64.zip` |
| Published by | the Release workflow | the Release workflow | a maintainer, on their Mac |
| Marks | normal | pre-release until the owner promotes one, normal after that | always pre-release |
| Homebrew PR | yes | from the promotion on | never |

- **A version never goes out with the other line's build.** The release tools refuse 2.x built for macOS 15.4 and 3.x built for macOS 14.
- **Test versions.** `bash scripts/release.sh v3.0.0-beta.1` tags the tip of `next`, waits for that tag's CI, signs and publishes. The number exists only in the tag: `Info.plist` on `next` keeps a released version, because the commit that changes it is what the Release workflow publishes. The notes come from `CHANGELOG-3.0.md`. Put `--dry-run` first to see the plan without changing anything.
- **Merging `next` into `main` publishes nothing.** Merge with a merge commit when no 2.x release is waiting to be published. Before the merge, cut `release/2.x` from `main`, in this order: `release/2.x` stands under `push: branches:` in `main`'s `ci.yml` (without it no release there is ever built, and the Release workflow reports an error after 15 minutes); the branch has the same ruleset as `main`, because its commits are signed with the release key (the command is in #117); then push the branch.
- **3.0.0** is a normal release PR with `prepare --bump major`, which the owner decides. It also moves `CHANGELOG-3.0.md` into `CHANGELOG.md`. No other version can follow the merge. Before you merge it, the cask in cliecy/homebrew-tap needs the `livecheck` lines from `scripts/cask.py`: Homebrew's audit reads the version tags, and without those lines every tap PR fails once `v3.0.0` exists.
- **Promoting.** 3.0.0 and its fixes come out as pre-releases, which only copies of 3.x are offered. `bash scripts/release.sh --promote v3.0.0` is the one switch: from then on updated copies of 2.x offer it on Macs that can run it, and it opens the Homebrew PR. Run it again if it fails half way. Later 3.x releases are normal ones. The owner decides when. A tag with a hyphen never counts as a promotion, whatever its mark says.
- **Latest belongs to version 2.** Copies up to 2.1.0 offer whatever is Latest, on every Mac, also where it cannot run. So the newest 2.x always takes it when it is published, and 3.x never does. Only `bash scripts/release.sh --promote --latest vX.Y.Z` gives it to a 3.x. The next 2.x release takes it back and says so in its log; run that command again if Latest should stay on 3.x.
- **Withdrawing a version.** For 2.x, mark the release as a pre-release and give Latest to the previous 2.x at once (`gh release edit vX.Y.Z --latest`), or GitHub may pick a 3.x. For 3.x that mark is not enough, because copies of 3.x ignore it: delete the release and keep its tag. Never turn a release back into a draft, because the next push would publish it again.
- **2.x after 3.0.** Fix on `main` first, copy the fix to `release/2.x`, and open the release PR into `release/2.x`. Its files, notes and Homebrew entries are what they were. To publish by hand, use the `scripts/release.sh` from `main`: the copy on `release/2.x` only looks at `main`.

### Release notes

Write the notes in both English and Simplified Chinese, following the format of the [v1.2.0 release](https://github.com/cliecy/WorkspaceMenu/releases/tag/v1.2.0):

- One bullet for each change a user can notice, saying what changed for them rather than how the code changed.
- An **Upgrade notes** section. Always say that the app is self-signed and not notarized. A change in signing identity may require Accessibility re-enabled (remove and re-add WorkspaceMenu under System Settings → Privacy & Security → Accessibility) and a first launch through **Open Anyway**. Also mention changed defaults, removed settings and any macOS version caveats.
- For an upstream sync, name the AeroSpace version and the fixes users will notice.
- The install and checksum steps, as in the previous release.
- A short verification note that lists which checks ran.

### CHANGELOG

[CHANGELOG.md](CHANGELOG.md) has an English and a Simplified Chinese part. Each starts with an `Unreleased` section (`未发布` in the Chinese part). Every PR into `main` that users would notice adds one line to both `Unreleased` sections, in the PR itself. PRs into the 3.0 line don't touch this file. When you release, rename `Unreleased` to the version and start a new empty `Unreleased`.

## Website

[site/](site/) is the website, published at <https://cliecy.github.io/WorkspaceMenu/> by [pages.yml](.github/workflows/pages.yml) on every push to `main` that changes it. It is plain HTML, CSS and one script, with no build step. To look at it, run `python3 -m http.server -d site`.

- `site/index.html` (English) and `site/zh/index.html` (Simplified Chinese) have the same structure. Change both in the same PR; `tests/test_site.py` checks this.
- The page sells the app, so keep the text short, but everything it says must be true of the latest release. The desktop in it follows the app's real rules: a click on the strip only opens the panel, a click in the panel only selects, and shortcuts switch. When a release changes the strip, the panel, a layout or a default shortcut, change the page too.
- Use made-up apps and drawings in the demo, not other companies' icons.
- The READMEs are posters that lead to the website: the pictures in `docs/images/`, the install command and links, and nothing else. Details go into `docs/` (installing, updating and removing into `docs/install.md`). Change `README.md` and `README.zh-CN.md` together.
- The posters are recordings of the website. When the page changes in a way they show, record them again with `docs/images/record.js` (how is at its top) in both languages.

## Issues and pull requests

Check open items with `gh issue list --state open` and `gh pr list --state open`. Reply in the language the person wrote in.

Triage:

- **Merge** an external PR that meets the bar below. Squash-merge it and add its CHANGELOG line if the author didn't.
- **Ask the owner** about feature requests that change defaults or scope, anything involving security, signing or licensing, and anything you are not sure about. Use the coordinator or the issue itself, and wait before acting.
- **Reply** to questions, duplicates (link the original) and reports that need more information. Ask for the steps in CONTRIBUTING.md and the sanitized report from Settings → Health. Don't ask for personal configs or logs. Close an issue only when the fix is released or the reporter confirms.
- Engine bugs that also exist upstream: fix them here if they are small, and point to an existing upstream discussion if there is one.

An external PR can be merged when all of these hold:

- CI is green.
- The change is clear, focused and within the project's scope: a menu bar workspace manager with the embedded engine.
- It doesn't touch the LICENSE files, the dependency notices, `.github/`, `scripts/package.sh`, the signing and release scripts or the review and release automation (`scripts/pr_gate.py`, `scripts/pr_report.py`, `scripts/prepare_release.py`).
- It doesn't bundle unrelated changes, generated builds or local settings.
- Engine changes come with an UPSTREAM.md update. User-visible changes come with CHANGELOG lines and keep the two READMEs in sync.

If a PR meets everything except a small fix, ask the author to make it. Don't push to their branch without asking.

The [PR checks workflow](.github/workflows/pr-review.yml) runs `scripts/pr_gate.py` from `main` on every PR: the rules above that can be read from file names and CHANGELOG lines. It needs no secrets and never runs scripts from the PR. Fork PRs get a read-only token, so they may have no label or comment, but the job result still counts. It sets one label (`ready-to-merge`, `needs-changes`, `needs-owner` or `blocked`; `ready-for-next` instead of `ready-to-merge` on the 3.0 line) and one comment, and its **Merge checks** job fails unless the result is one of the two ready labels. The rules depend on the base branch, so changing it re-runs them and removes `owner-approved`. Two labels, which only people with triage access (the maintainers) can set, adjust it, and adding or removing either re-runs the job: `owner-approved` accepts a `needs-owner` result, and `no-changelog` records that users cannot notice the change, so the CHANGELOG rule is skipped while every other rule (UPSTREAM.md, protected files, menu bar, READMEs) still applies. Use `no-changelog` only for refactors, tests, docs for maintainers, CI, changes behind a hidden flag, and the intermediate steps of a staged migration that users cannot notice yet. The PR that makes a migration visible to users writes the CHANGELOG lines for the whole change. Anything users can notice needs its CHANGELOG lines.

### Scheduled maintainer

A Claude Code scheduled task owned by the owner runs every hour in a maintainer's Claude Code session that has GitHub access to this repository. Its stored prompt is the authority for what it may do; this section only describes it. Each run it reviews each open PR once per head commit (one COMMENT review whose body starts with `<!-- claude-review sha=<head sha> -->`), squash-merges the maintainers' PRs and release PRs when CI, Merge checks and its own review are clean, replies to issues where AGENTS.md says a reply is due, opens and merges release PRs (step 1 above), which publishes the release through step 2, follows up on a release that did not publish, merges the Homebrew tap PR, and ends with a summary for the maintainers. It never touches `next`, a `claude/3.0-*` branch or a pull request into one of them (see "The 3.0 line"), never merges external PRs, never signs, and leaves anything this file says to ask the owner about to the maintainers.

For a PR that changes how the strip or the panel looks, the review checks the change against "Menu bar budget" by looking at the images, not only the code. The script renders only on macOS. When the task runs on a Mac, it renders the images itself from an up-to-date `main` checkout with `bash scripts/render-panel.sh --base origin/main --head <PR head ref>`, which uses main's harness on the PR's sources (never the app), looks at every changed pair, and compares them with any images in the description. This compiles and runs the PR's app code, so it renders only after reading the whole diff and finding nothing that starts processes, touches files outside the build folder or uses the network; otherwise, or if the script fails on the PR's sources, it leaves the renders to the maintainers. Elsewhere (the task usually runs on Linux) it relies on the images in the description, and if they are missing or don't cover the change it asks a maintainer to render them, without blocking the PR for that alone. A PR without before/after images in its description gets a review that asks for them and says what the task's own renders showed, if it made any. Its stored prompt needs the same rule.

Its code review result is shown with two labels, separate from the Merge checks labels:

- `claude-changes-requested`: the code review found problems to fix in this commit.
- `claude-needs-owner`: the code review leaves a decision to the maintainers.

A review of a newer commit that finds nothing removes both. The task does not merge a PR that has either label. `ready-to-merge` and the other Merge checks labels only report the rules in `scripts/pr_gate.py` (protected files, CHANGELOG, UPSTREAM.md, READMEs); a PR can be `ready-to-merge` and still carry `claude-changes-requested`, and then it is not ready.
