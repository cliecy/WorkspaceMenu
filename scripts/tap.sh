#!/bin/bash
# Proposes a published version to Homebrew (cliecy/homebrew-tap). The Release workflow and scripts/release.sh use it.
#   tap.sh push FOLDER VERSION SHA256 ZIP   in a fresh clone of the tap: change the cask, commit it and push a branch.
#                                           Prints the branch, or nothing if the cask has this version already.
#   tap.sh open BRANCH VERSION SHA256       open the pull request, or print the one that is open
# Both can run again after any failure. They are separate because the push shows whether the cask can be changed at
# all, before anything else about a release becomes public.
set -euo pipefail

tap=cliecy/homebrew-tap
release=https://github.com/cliecy/WorkspaceMenu/releases/tag

case "${1:-}" in
push)
    folder=$2 version=$3 sha256=$4 zip=$5 cask=Casks/workspacemenu.rb
    tools=$(cd "$(dirname "$0")" && pwd)
    cd "$folder"
    python3 -B "$tools/cask.py" "$cask" "$version" "$sha256" "$zip"
    grep -q "version \"$version\"" "$cask" && grep -q "sha256 \"$sha256\"" "$cask" \
        || { echo "Could not update $cask" >&2; exit 1; }
    if git diff --quiet; then
        echo "Homebrew already has $version." >&2
        exit 0
    fi
    git commit -qam "workspacemenu $version"
    # An earlier try may have pushed its branch. It is used again if it would change the cask to the same thing;
    # if the cask on main changed in the meantime, it is out of date and a new branch takes its place.
    branch="workspacemenu-$version" n=1
    while git rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; do
        if git diff --quiet "refs/remotes/origin/$branch" -- "$cask"; then
            echo "$branch"
            exit 0
        fi
        echo "$branch is out of date. Close its pull request if it has one." >&2
        n=$((n + 1))
        branch="workspacemenu-$version-$n"
    done
    git push -q origin "HEAD:refs/heads/$branch"
    echo "$branch"
    ;;
open)
    branch=$2 version=$3 sha256=$4
    url=$(gh api "repos/$tap/pulls?state=open&head=${tap%%/*}:$branch" --jq '.[0].html_url // empty')
    [[ -n $url ]] || url=$(gh api "repos/$tap/pulls" -f title="workspacemenu $version" -f head="$branch" -f base=main \
        -f body="Update WorkspaceMenu to [$version]($release/v$version). SHA-256 of the published ZIP: \`$sha256\`." \
        --jq .html_url)
    echo "$url"
    ;;
*)
    echo "Usage: $0 push FOLDER VERSION SHA256 ZIP | $0 open BRANCH VERSION SHA256" >&2
    exit 2
    ;;
esac
