#!/bin/bash
# Render the menu bar strip and panel to PNG files from mock workspaces, for PR screenshots.
#
#   bash scripts/render-panel.sh [--base <ref>] [--head <ref>] [--out <dir>]
#
# Without --base it renders the current checkout into <dir> (default build/render-panel/after).
# With --base it also renders <ref> into <dir>/before, the current checkout into <dir>/after, and puts each
# pair side by side in <dir>/compare (default <dir>: build/render-panel).
# --head renders <ref> instead of the current checkout, with this checkout's harness and script: a reviewer runs
# it from main, e.g. `git fetch origin pull/<n>/head` and then --base origin/main --head FETCH_HEAD.
# Other refs are checked out in temporary git worktrees that are removed afterwards.
#
# It compiles tools/render-panel/main.swift with the app's sources and -D TESTING, like the host tests in
# scripts/test.sh, and needs macOS (xcrun, AppKit). The harness never starts the app, the engine or the
# aerospace CLI, and no window reaches the screen. It does compile and run the checked-out app code
# (models and views), so render only code you have read: a PR's code runs on your machine.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD

base=""
head=""
out=""
while [ $# -gt 0 ]; do
    case "$1" in
        --base) base=${2:?--base needs a git ref}; shift 2 ;;
        --head) head=${2:?--head needs a git ref}; shift 2 ;;
        --out) out=${2:?--out needs a directory}; shift 2 ;;
        -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

harness=("$root/tools/render-panel/main.swift" "$root/tests/TestDefaults.swift")
modules="$root/build/modules"
mkdir -p "$modules"
# Belt and braces: even if some code path looked for the CLI, it would find none.
export AEROSPACE_CLI=/nonexistent/aerospace

# compile <source tree> <binary>
compile() {
    local tree=$1 binary=$2
    # Older checkouts can't mark a maximized window, or count windows out of view; there the scenario shows the panel
    # without the line.
    local hints=()
    [ ! -f "$tree/WorkspaceMenu/MaximizedHint.swift" ] || hints+=("-DMAXIMIZED_HINT")
    ! grep -qs "struct WindowsAside" "$tree"/WorkspaceMenu/*.swift || hints+=("-DWINDOWS_ASIDE")
    ! grep -qs "var dropChip" "$tree"/WorkspaceMenu/UI/*.swift || hints+=("-DDROP_CHIP")
    # Common/workspaceMenu is shared with the engine and has no engine dependencies. Older checkouts have less of it, or none.
    (cd "$tree" && xcrun swiftc -D TESTING ${hints[@]+"${hints[@]}"} -suppress-warnings -module-cache-path "$modules" \
        $(find WorkspaceMenu Vendor/AeroSpace/Sources/Common/workspaceMenu -name '*.swift' 2>/dev/null) "${harness[@]}" -o "$binary")
}

worktrees=()
cleanup() {
    local tree
    for tree in ${worktrees[@]+"${worktrees[@]}"}; do
        git worktree remove --force "$tree" >/dev/null 2>&1 || rm -rf "$tree"
    done
    git worktree prune >/dev/null 2>&1 || true
}
trap cleanup EXIT

# checkout <ref>: prints a temporary worktree with <ref> checked out
checkout() {
    git rev-parse --verify --quiet "$1^{commit}" >/dev/null || { echo "unknown ref: $1" >&2; exit 2; }
    local tree
    tree=$(mktemp -d "${TMPDIR:-/tmp}/render-panel.XXXXXX")
    if ! git worktree add --detach --quiet "$tree" "$1" >&2; then
        rm -rf "$tree"
        git worktree prune >/dev/null 2>&1 || true
        exit 1
    fi
    echo "$tree"
}

# The harness comes from this checkout, so sources that renamed what it uses don't compile.
compile_head() {
    compile "$head_tree" "$root/build/render-panel-bin" || {
        echo "error: the harness does not compile against ${head:-this checkout}; nothing was rendered" >&2
        exit 1
    }
}

mkdir -p build
head_tree=$root
if [ -n "$head" ]; then
    head_tree=$(checkout "$head")
    worktrees+=("$head_tree")
fi

if [ -z "$base" ]; then
    out=${out:-build/render-panel/after}
    mkdir -p "$out"
    rm -f "$out"/*.png
    compile_head
    build/render-panel-bin render "$out"
    exit 0
fi

out=${out:-build/render-panel}
base_tree=$(checkout "$base")
worktrees+=("$base_tree")
rm -rf "$out/before" "$out/after" "$out/compare"
mkdir -p "$out/before" "$out/after" "$out/compare"

compile_head
build/render-panel-bin render "$out/after"
if ! compile "$base_tree" "$root/build/render-panel-base-bin"; then
    echo "warning: the harness does not compile against $base; only the after images were rendered" >&2
elif ! build/render-panel-base-bin render "$out/before"; then
    echo "warning: rendering $base failed; the before images may be missing" >&2
fi

for after in "$out"/after/*.png; do
    name=$(basename "$after")
    build/render-panel-bin pair "$out/before/$name" "$after" "$out/compare/$name"
done
for before in "$out"/before/*.png; do
    [ -e "$before" ] || continue
    name=$(basename "$before")
    [ -e "$out/after/$name" ] || build/render-panel-bin pair "$before" "$out/after/$name" "$out/compare/$name"
done
echo "Before/after images: $out/compare"
