#!/bin/bash
# Tag, sign and publish a release on the maintainer's Mac:
#   bash scripts/release.sh vX.Y.Z             a release, after its "Release X.Y.Z" PR is merged and CI passed
#   bash scripts/release.sh vX.Y.Z-beta.N      a test version of 3.x from the tip of next
#   bash scripts/release.sh --promote vX.Y.Z   offer a 3.x pre-release to everyone whose Mac can run it
# With --dry-run first, it says what it would do and stops before it changes anything.
#
# scripts/release_plan.py decides which commit, build and marks a tag gets (AGENTS.md "Two lines"). This script
#   1. tags the release commit if the tag does not exist yet (after checking the version, the notes and CI),
#      and pushes the tag,
#   2. checks out the tag in a separate worktree (your checkout is not touched),
#   3. creates a draft release with notes from scripts/prepare_release.py if there is none,
#   4. waits for the tag's CI run and downloads its artifact,
#   5. signs it with scripts/sign-package.sh release (the pinned identity, offline),
#   6. uploads the signed ZIP and checksum to the draft, downloads them again and compares,
#   7. publishes the release after you confirm; a test version stays a pre-release,
#   8. opens a PR in cliecy/homebrew-tap with the new version and SHA-256, never for a pre-release.
# --promote takes the pre-release mark off a published 3.x and does step 8. It leaves the Latest mark alone.
# Cloud agents cannot push tags or create releases, so steps 1 and 3 live here.
# It never runs WorkspaceMenu or the aerospace CLI.
set -euo pipefail
cd "$(dirname "$0")/.."

dry="" promote=""
while [[ ${1:-} == --* ]]; do
    case "$1" in
        --dry-run) dry=yes ;;
        --promote) promote=yes ;;
        *) break ;;
    esac
    shift
done
tag="${1:-}"
[[ $# == 1 && $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] \
    || { echo "Usage: $0 [--dry-run] [--promote] vX.Y.Z | $0 [--dry-run] vX.Y.Z-beta.N" >&2; exit 2; }
version="${tag#v}"
repo=cliecy/WorkspaceMenu
tap=cliecy/homebrew-tap

[[ $(uname) == Darwin ]] || { echo "Run this on the maintainer's Mac." >&2; exit 1; }
command -v gh >/dev/null || { echo "Install the GitHub CLI: brew install gh" >&2; exit 1; }

die() { echo "$*" >&2; exit 1; }
value() { sed -n "s/^$1=//p" <<<"$2"; }

update_cask() {  # SHA-256 of the published ZIP
    echo "==> Updating the Homebrew cask"
    local sha256=$1 tapdir root=$PWD
    tapdir=$(mktemp -d)
    gh repo clone "$tap" "$tapdir" -- --quiet
    (
        cd "$tapdir"
        branch="workspacemenu-$version"
        git switch -c "$branch"
        python3 -B "$root/scripts/cask.py" Casks/workspacemenu.rb "$version" "$sha256" "$zip"
        grep -q "version \"$version\"" Casks/workspacemenu.rb && grep -q "sha256 \"$sha256\"" Casks/workspacemenu.rb \
            || { echo "Could not update Casks/workspacemenu.rb" >&2; exit 1; }
        git commit -qam "workspacemenu $version"
        git push -q -u origin "$branch"
        gh pr create -R "$tap" --head "$branch" --title "workspacemenu $version" \
            --body "Update WorkspaceMenu to [$version](https://github.com/$repo/releases/tag/$tag). SHA-256 of the published ZIP: \`$sha256\`."
    )
    rm -rf "$tapdir"
    echo "Done. Merge the tap PR after its checks pass."
}

echo "==> Checking $tag"
git fetch --quiet origin
plan=$(python3 -B scripts/release_plan.py --repo "$repo" tag "$tag")
sha=$(value sha "$plan")
branch=$(value branch "$plan")
zip=$(value zip "$plan")
artifact=$(value artifact "$plan")
beta=$(value beta "$plan")

if [[ -n $promote ]]; then
    [[ $beta == no && ${version%%.*} -ge 3 ]] || die "Only a finished 3.x version can be promoted."
    state=$(gh release view "$tag" -R "$repo" --json isDraft,isPrerelease --jq '"\(.isDraft) \(.isPrerelease)"')
    [[ $state == "false true" ]] || die "$tag is not a published pre-release."
    echo "    $zip will be offered by the update check of 2.x, on Macs that can run it, and by Homebrew."
    echo "    The Latest mark stays where it is."
    [[ -z $dry ]] || { echo "Dry run: nothing changed."; exit 0; }
    check=$(mktemp -d)
    gh release download "$tag" -R "$repo" -p "$zip" -p "$zip.sha256" -D "$check"
    (cd "$check" && shasum -a 256 -c "$zip.sha256")
    sha256=$(awk '{print $1}' "$check/$zip.sha256")
    rm -rf "$check"
    read -r -p "Promote WorkspaceMenu $version now? [y/N] " answer
    [[ $answer == [yY] ]] || die "Nothing done."
    gh release edit "$tag" -R "$repo" --prerelease=false --latest=false
    update_cask "$sha256"
    exit 0
fi

marks=$(python3 -B scripts/release_plan.py --repo "$repo" marks "$tag")
read -r -a flags <<<"$(value flags "$marks")"
homebrew=$(value homebrew "$marks")
git log -1 --format="    %h %s ($branch)" "$sha"
echo "    $zip, published with ${flags[*]}, Homebrew: $homebrew"
[[ -z $dry ]] || { echo "Dry run: nothing changed."; exit 0; }

if [[ $(value exists "$plan") == no ]]; then
    read -r -p "Tag this commit as $tag and push the tag? [y/N] " answer
    [[ $answer == [yY] ]] || die "Nothing done."
    git tag "$tag" "$sha"
    git push --quiet origin "refs/tags/$tag"
fi

work="build/release-worktree-$version"
rm -rf "$work"
git worktree prune
git worktree add --quiet --detach "$work" "$sha"
trap 'git worktree remove --force "$work" >/dev/null 2>&1 || true' EXIT

if ! gh release view "$tag" -R "$repo" >/dev/null 2>&1; then
    echo "==> Creating the draft release"
    kind=(--draft)
    if [[ $beta == yes ]]; then kind+=(--prerelease); fi
    notes=$(mktemp)
    python3 -B "$work/scripts/prepare_release.py" --root "$work" notes "$version" > "$notes"
    gh release create "$tag" -R "$repo" "${kind[@]}" --verify-tag --title "WorkspaceMenu $version" --notes-file "$notes"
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
gh run download "$run" -R "$repo" -n "$artifact" -D "$work/build/ci"

echo "==> Signing (scripts/sign-package.sh release)"
(
    cd "$work"
    # A test version is named by its tag; Info.plist at that commit still has the last released version.
    if [[ $beta == yes ]]; then export WORKSPACEMENU_VERSION="$version"; fi
    bash scripts/sign-package.sh release
)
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
gh release edit "$tag" -R "$repo" --draft=false "${flags[@]}"
echo "Published https://github.com/$repo/releases/tag/$tag"

if [[ $homebrew == yes ]]; then
    update_cask "$(awk '{print $1}' "$out/$zip.sha256")"
else
    echo "This is a pre-release: neither the update check of 2.x nor Homebrew offers it."
fi
