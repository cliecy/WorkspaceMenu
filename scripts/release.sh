#!/bin/bash
# Sign and publish a drafted release on the maintainer's Mac:
#   bash scripts/release.sh vX.Y.Z
# vX.Y.Z is already tagged on main and has a draft release (AGENTS.md "How to release"). This script
#   1. checks out the tag in a separate worktree (your checkout is not touched),
#   2. downloads the CI artifact of the tag's passing CI run,
#   3. signs it with scripts/sign-package.sh release (the pinned identity, offline),
#   4. uploads the signed ZIP and checksum to the draft, downloads them again and compares,
#   5. publishes the release,
#   6. opens a PR in cliecy/homebrew-tap with the new version and SHA-256.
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

echo "==> Checking $tag"
git fetch --quiet origin "refs/tags/$tag:refs/tags/$tag"
sha=$(git rev-parse "$tag^{commit}")
draft=$(gh release view "$tag" -R "$repo" --json isDraft --jq .isDraft)
[[ $draft == true ]] || { echo "$tag is not a draft release (already published?)." >&2; exit 1; }
git merge-base --is-ancestor "$sha" origin/main 2>/dev/null || git fetch --quiet origin main
git merge-base --is-ancestor "$sha" origin/main || { echo "$tag is not on main." >&2; exit 1; }

echo "==> Finding the CI run for $tag ($sha)"
run=$(gh run list -R "$repo" --workflow ci.yml --branch "$tag" --limit 5 \
        --json databaseId,headSha,conclusion \
        --jq "[.[] | select(.headSha == \"$sha\" and .conclusion == \"success\")][0].databaseId // empty")
[[ -n $run ]] || { echo "No passing CI run for $tag yet. Wait for it: gh run list -R $repo --branch $tag" >&2; exit 1; }

work="build/release-worktree-$version"
rm -rf "$work"
git worktree prune
git worktree add --quiet --detach "$work" "$sha"
trap 'git worktree remove --force "$work" >/dev/null 2>&1 || true' EXIT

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
