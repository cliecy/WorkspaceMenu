#!/bin/bash
# Tag, sign and publish a release on the maintainer's Mac:
#   bash scripts/release.sh vX.Y.Z             a release, after its "Release X.Y.Z" PR is merged and CI passed
#   bash scripts/release.sh vX.Y.Z-beta.N      a test version of 3.x from the tip of next
#   bash scripts/release.sh --promote vX.Y.Z   offer a 3.x pre-release to everyone whose Mac can run it
# With --dry-run first, it says what it would do and stops before it changes anything.
# All of them can be run again after any failure, also to finish what the Release workflow began: they go on from there.
#
# scripts/release_plan.py decides which commit, build and marks a tag gets (AGENTS.md "Two lines"). This script
#   1. finds the commit, after checking the version, the notes and CI, and asks,
#   2. checks it out in a separate worktree (your checkout is not touched),
#   3. creates a draft release with notes from scripts/prepare_release.py if there is none, then pushes the tag,
#   4. waits for CI and downloads its artifact: for a test version the tag's own run, which built it with its number,
#   5. signs it with scripts/sign-package.sh release (the pinned identity, offline),
#   6. uploads the signed ZIP and checksum to the draft, downloads them again and compares,
#   7. publishes the release after you confirm; a test version stays a pre-release,
#   8. opens a PR in cliecy/homebrew-tap with the new version and SHA-256, never for a pre-release.
# --promote pushes the cask's branch to the tap, takes the pre-release mark off a published 3.x, and opens the PR. It
# leaves the Latest mark alone. With --latest as well it moves that mark to the 3.x version; nothing else ever does.
# Cloud agents cannot push tags or create releases, so steps 1 and 3 live here.
# It never runs WorkspaceMenu or the aerospace CLI.
set -euo pipefail
cd "$(dirname "$0")/.."

dry="" promote="" latest=""
while [[ ${1:-} == --* ]]; do
    case "$1" in
        --dry-run) dry=yes ;;
        --promote) promote=yes ;;
        --latest) latest=yes ;;
        *) break ;;
    esac
    shift
done
tag="${1:-}"
[[ $# == 1 && $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ && ( -z $latest || -n $promote ) ]] \
    || { echo "Usage: $0 [--dry-run] [--promote [--latest]] vX.Y.Z | $0 [--dry-run] vX.Y.Z-beta.N" >&2; exit 2; }
version="${tag#v}"
repo=cliecy/WorkspaceMenu
tap=cliecy/homebrew-tap

[[ $(uname) == Darwin ]] || { echo "Run this on the maintainer's Mac." >&2; exit 1; }
command -v gh >/dev/null || { echo "Install the GitHub CLI: brew install gh" >&2; exit 1; }

die() { echo "$*" >&2; exit 1; }
value() { sed -n "s/^$1=//p" <<<"$2"; }

# Both are called as x=$(…), where bash turns -e off. A failure must not look like "nothing to do".
published_checksum() {  # downloads the published ZIP, checks it and prints its SHA-256
    set -e
    local folder
    folder=$(mktemp -d)
    gh release download "$tag" -R "$repo" -p "$zip" -p "$zip.sha256" -D "$folder"
    (cd "$folder" && shasum -a 256 -c "$zip.sha256" >&2)
    awk '{print $1}' "$folder/$zip.sha256"
    rm -rf "$folder"
}

push_cask() {  # SHA-256 -> the tap's branch, or nothing if Homebrew has this version
    set -e
    local folder
    folder=$(mktemp -d)
    gh repo clone "$tap" "$folder" -- --quiet
    bash scripts/tap.sh push "$folder" "$version" "$1" "$zip"
    rm -rf "$folder"
}

update_cask() {  # SHA-256
    echo "==> Updating the Homebrew cask"
    local branch
    branch=$(push_cask "$1")
    if [[ -n $branch ]]; then
        bash scripts/tap.sh open "$branch" "$version" "$1"
        echo "Done. Merge the tap PR after its checks pass."
    fi
}

echo "==> Checking $tag"
git fetch --quiet origin
plan=$(python3 -B scripts/release_plan.py --repo "$repo" tag "$tag")
sha=$(value sha "$plan")
branch=$(value branch "$plan")
zip=$(value zip "$plan")
artifact=$(value artifact "$plan")
beta=$(value beta "$plan")
state=$(value state "$plan")

if [[ -n $promote ]]; then
    [[ $beta == no && ${version%%.*} -ge 3 ]] || die "Only a finished 3.x version can be promoted."
    [[ $state == published ]] || die "$tag is not published yet."
    marked=$(gh release view "$tag" -R "$repo" --json isPrerelease --jq .isPrerelease)
    if [[ $marked == true ]]; then
        echo "    $zip will be offered by the update check of 2.x, on Macs that can run it, and by Homebrew."
    else
        echo "    $tag is promoted already. Checking that Homebrew has it."
    fi
    if [[ -n $latest ]]; then
        echo "    The Latest mark moves to $tag: copies up to 2.1.0 will offer it on every Mac, also where it cannot run."
    else
        echo "    The Latest mark stays where it is."
    fi
    [[ -z $dry ]] || { echo "Dry run: nothing changed."; exit 0; }
    sha256=$(published_checksum)
    read -r -p "Promote WorkspaceMenu $version now? [y/N] " answer
    [[ $answer == [yY] ]] || die "Nothing done."
    trap 'echo "Not finished. Run the same command again: it goes on from here." >&2' ERR
    # The tap first: if the cask cannot be changed, nothing is public yet. The PR comes last, because the tap may
    # merge it at once.
    cask_branch=$(push_cask "$sha256")
    if [[ -n $latest ]]; then
        gh release edit "$tag" -R "$repo" --prerelease=false --latest
    elif [[ $marked == true ]]; then
        gh release edit "$tag" -R "$repo" --prerelease=false --latest=false
    fi
    if [[ -n $cask_branch ]]; then
        bash scripts/tap.sh open "$cask_branch" "$version" "$sha256"
        echo "Done. Merge the tap PR after its checks pass."
    fi
    exit 0
fi

state_now() { python3 -B scripts/release_plan.py --repo "$repo" state "$tag"; }

read_marks() {
    local marks
    marks=$(python3 -B scripts/release_plan.py --repo "$repo" marks "$tag")
    read -r -a flags <<<"$(value flags "$marks")"
    homebrew=$(value homebrew "$marks")
    note=$(value note "$marks")
}
read_marks
git log -1 --format="    %h %s ($branch)" "$sha"
if [[ $state == published ]]; then
    echo "    $tag is already published. Homebrew: $homebrew"
    [[ -z $dry ]] || { echo "Dry run: nothing changed."; exit 0; }
    if [[ $homebrew == yes ]]; then
        sha256=$(published_checksum)
        update_cask "$sha256"
    fi
    exit 0
fi
echo "    $zip, published with ${flags[*]}, Homebrew: $homebrew"
echo "    $note"
[[ -z $dry ]] || { echo "Dry run: nothing changed."; exit 0; }

exists=$(value exists "$plan")
if [[ $exists == no ]]; then
    read -r -p "Tag this commit as $tag and push the tag? [y/N] " answer
    [[ $answer == [yY] ]] || die "Nothing done."
fi

work="build/release-worktree-$version"
rm -rf "$work"
git worktree prune
git worktree add --quiet --detach "$work" "$sha"
trap 'git worktree remove --force "$work" >/dev/null 2>&1 || true' EXIT

# The draft comes before the tag: a tag without a release then always means that the release was withdrawn, and the
# Release workflow leaves it alone. A draft of version 3 is a pre-release from the start: if somebody publishes it on
# the website, it must not become Latest.
if [[ $state == none ]]; then
    echo "==> Creating the draft release"
    kind=(--draft)
    if [[ ${version%%.*} -ge 3 ]]; then kind+=(--prerelease); fi
    notes=$(mktemp)
    python3 -B "$work/scripts/prepare_release.py" --root "$work" notes "$version" > "$notes"
    gh release create "$tag" -R "$repo" "${kind[@]}" --title "WorkspaceMenu $version" --notes-file "$notes"
    rm -f "$notes"
fi
# Without a local tag, which would be in the way of the next try if this fails.
[[ $exists == yes ]] || git push --quiet origin "$sha:refs/tags/$tag"

# A tag that the Release workflow pushed has no CI run of its own, so a release takes the run of its commit.
echo "==> Waiting for the CI run of $tag ($sha)"
if [[ $beta == yes ]]; then of=(--branch "$tag"); else of=(--commit "$sha"); fi
run=""
for _ in $(seq 1 120); do
    line=$(gh run list -R "$repo" --workflow ci.yml "${of[@]}" --event push --limit 20 \
            --json databaseId,headSha,headBranch,status,conclusion \
            --jq "[.[] | select(.headSha == \"$sha\" and (.headBranch == \"$tag\" or (.headBranch | test(\"^v[0-9]\") | not)))]
                  | (map(select(.conclusion == \"success\")) + .)[0] // empty | \"\(.databaseId) \(.status) \(.conclusion)\"")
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

# While this waits or signs, a push to main can let the Release workflow finish the same draft with its own ZIP, which
# has another checksum. Two tries must not mix.
echo "==> Uploading to the draft release"
[[ $(state_now) == draft ]] || die "$tag changed while this ran: the Release workflow goes on with it too. Nothing more done here. Run this again to finish or check it."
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
[[ $answer == [yY] ]] || { echo "Left as a draft. Run this again to publish it.$([[ $beta == yes ]] || echo " The next push to $branch publishes it too.")"; exit 0; }
[[ $(state_now) == draft && $(gh release download "$tag" -R "$repo" -p "$zip.sha256" -O -) == "$(cat "$out/$zip.sha256")" ]] \
    || die "$tag changed while this ran: the Release workflow goes on with it too. Nothing more done here. Run this again to finish or check it."
read_marks  # another version may have come out while this waited
gh release edit "$tag" -R "$repo" --draft=false "${flags[@]}"
echo "Published https://github.com/$repo/releases/tag/$tag (${flags[*]}). $note"

if [[ $homebrew == yes ]]; then
    update_cask "$(awk '{print $1}' "$out/$zip.sha256")"
elif [[ ${flags[0]} == --prerelease ]]; then
    echo "This is a pre-release: neither the update check of 2.x nor Homebrew offers it."
fi
