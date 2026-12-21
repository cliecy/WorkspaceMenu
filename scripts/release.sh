#!/bin/bash
# Tag, sign and publish a release on the maintainer's Mac:
#   bash scripts/release.sh vX.Y.Z
# Run it after the "Release X.Y.Z" PR is merged and CI passed on main. This script
#   1. tags the release commit on main (the last one that changed Info.plist) as vX.Y.Z if the tag does not exist yet (after checking the version,
#      the CHANGELOG section and main's CI), and pushes the tag,
#   2. checks out the tag in a separate worktree (your checkout is not touched),
#   3. creates a draft release with notes from scripts/prepare_release.py if there is none,
#   4. waits for the tag's CI run and downloads its artifact,
#   5. signs it with scripts/sign-package.sh release (the pinned identity, offline),
#   6. uploads the signed ZIP and checksum to the draft, downloads them again and compares,
#   7. publishes the release after you confirm,
#   8. opens a PR in cliecy/homebrew-tap with the new version and SHA-256.
# Cloud agents cannot push tags or create releases, so steps 1 and 3 live here.
# It never runs WorkspaceMenu or the aerospace CLI.
set -euo pipefail
cd "$(dirname "$0")/.."

tag="${1:-}"
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Usage: $0 vX.Y.Z" >&2; exit 2; }
version="${tag#v}"
repo=cliecy/WorkspaceMenu
tap=cliecy/homebrew-tap
zip="WorkspaceMenu-$version-macOS-universal.zip"

[[ $(uname) == Darwin ]] || { echo "Run this on the maintainer's Mac." >&2; exit 1; }
command -v gh >/dev/null || { echo "Install the GitHub CLI: brew install gh" >&2; exit 1; }

die() { echo "$*" >&2; exit 1; }

echo "==> Checking $tag"
git fetch --quiet origin main
if ! git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null; then
    # Tag the release commit (the last one that changed Info.plist), not whatever main has merged since.
    sha=$(git log -1 --format=%H origin/main -- WorkspaceMenu/Info.plist)
    plist=$(mktemp)
    git show "$sha:WorkspaceMenu/Info.plist" > "$plist"
    main_version=$(plutil -extract CFBundleShortVersionString raw "$plist")
    rm -f "$plist"
    [[ $main_version == "$version" ]] || die "main is at $main_version, not $version. Merge the \"Release $version\" PR first."
    grep -q "^### v$version" < <(git show "$sha:CHANGELOG.md") || die "CHANGELOG.md on main has no v$version section."
    ci=$(gh run list -R "$repo" --workflow ci.yml --commit "$sha" --event push --limit 1 --json conclusion --jq '.[0].conclusion // empty')
    [[ $ci == success ]] || die "CI on the release commit ($sha) has not passed yet (${ci:-not finished}). Try again when it is green."
    git log -1 --format="    %h %s" "$sha"
    read -r -p "Tag this release commit as $tag and push the tag? [y/N] " answer
    [[ $answer == [yY] ]] || die "Nothing done."
    git tag "$tag" "$sha"
    git push --quiet origin "refs/tags/$tag"
fi
git fetch --quiet --force origin "refs/tags/$tag:refs/tags/$tag"
sha=$(git rev-parse "$tag^{commit}")
git merge-base --is-ancestor "$sha" origin/main || die "$tag is not on main."

work="build/release-worktree-$version"
rm -rf "$work"
git worktree prune
git worktree add --quiet --detach "$work" "$sha"
trap 'git worktree remove --force "$work" >/dev/null 2>&1 || true' EXIT

if ! gh release view "$tag" -R "$repo" >/dev/null 2>&1; then
    echo "==> Creating the draft release"
    notes=$(mktemp)
    python3 -B "$work/scripts/prepare_release.py" --root "$work" notes "$version" > "$notes"
    gh release create "$tag" -R "$repo" --draft --verify-tag --title "WorkspaceMenu $version" --notes-file "$notes"
    rm -f "$notes"
fi
draft=$(gh release view "$tag" -R "$repo" --json isDraft --jq .isDraft)
[[ $draft == true ]] || die "$tag is already published."

echo "==> Waiting for the CI run of $tag ($sha)"
run=""
for _ in $(seq 1 120); do
    line=$(gh run list -R "$repo" --workflow ci.yml --branch "$tag" --limit 5 \
            --json databaseId,headSha,status,conclusion \
            --jq "[.[] | select(.headSha == \"$sha\")][0] | select(. != null) | \"\(.databaseId) \(.status) \(.conclusion)\"")
    read -r id status conclusion <<<"$line"
    if [[ $status == completed ]]; then
        [[ $conclusion == success ]] || die "CI for $tag concluded $conclusion: https://github.com/$repo/actions/runs/$id"
        run=$id
        break
    fi
    echo "    ${status:-not started}, checking again in 30 s"
    sleep 30
done
[[ -n $run ]] || die "CI for $tag did not finish within an hour. Re-run this script later."

echo "==> Downloading the CI artifact from run $run"
gh run download "$run" -R "$repo" -n WorkspaceMenu-universal -D "$work/build/ci"

echo "==> Signing (scripts/sign-package.sh release)"
(cd "$work" && bash scripts/sign-package.sh release)
out="build/release-$version"
mkdir -p "$out"
cp "$work/build/release-$version/$zip" "$work/build/release-$version/$zip.sha256" "$out/"
(cd "$out" && shasum -a 256 -c "$zip.sha256")

echo "==> Uploading to the draft release"
gh release upload "$tag" -R "$repo" --clobber "$out/$zip" "$out/$zip.sha256"
check=$(mktemp -d)
gh release download "$tag" -R "$repo" -p "$zip" -p "$zip.sha256" -D "$check"
cmp "$check/$zip" "$out/$zip"
cmp "$check/$zip.sha256" "$out/$zip.sha256"
(cd "$check" && shasum -a 256 -c "$zip.sha256")
rm -rf "$check"

echo
gh release view "$tag" -R "$repo" --json body --jq .body | head -n 20
echo "..."
echo "Edit the draft notes at https://github.com/$repo/releases first if this release changes defaults or needs more upgrade notes."
read -r -p "Publish WorkspaceMenu $version now? [y/N] " answer
[[ $answer == [yY] ]] || { echo "Left as a draft. Re-run this script to publish."; exit 0; }
gh release edit "$tag" -R "$repo" --draft=false --latest
echo "Published https://github.com/$repo/releases/tag/$tag"

echo "==> Updating the Homebrew cask"
sha256=$(awk '{print $1}' "$out/$zip.sha256")
tapdir=$(mktemp -d)
gh repo clone "$tap" "$tapdir" -- --quiet
(
    cd "$tapdir"
    branch="workspacemenu-$version"
    git switch -c "$branch"
    sed -i '' -E "s/^  version \"[^\"]+\"/  version \"$version\"/; s/^  sha256 \"[0-9a-f]+\"/  sha256 \"$sha256\"/" Casks/workspacemenu.rb
    grep -q "version \"$version\"" Casks/workspacemenu.rb && grep -q "sha256 \"$sha256\"" Casks/workspacemenu.rb \
        || { echo "Could not update Casks/workspacemenu.rb" >&2; exit 1; }
    git commit -qam "workspacemenu $version"
    git push -q -u origin "$branch"
    gh pr create -R "$tap" --head "$branch" --title "workspacemenu $version" \
        --body "Update WorkspaceMenu to [$version](https://github.com/$repo/releases/tag/$tag). SHA-256 of the published ZIP: \`$sha256\`."
)
rm -rf "$tapdir"
echo "Done. Merge the tap PR after its checks pass."
