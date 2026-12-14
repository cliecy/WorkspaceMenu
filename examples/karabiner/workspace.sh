#!/bin/bash
# Shared by AeroSpace shortcuts and the Karabiner fallback when WorkspaceMenu is off.
set -euo pipefail
export PATH="${PATH}:/opt/homebrew/bin:/usr/local/bin"
aero=${AEROSPACE_CLI:-aerospace}

case "${1:-}" in
    next|prev)
        monitor=$("$aero" list-monitors --mouse --format '%{monitor-id}')
        [[ -n $monitor ]] || exit 0
        current=$("$aero" list-workspaces --monitor "$monitor" --visible --format '%{workspace}')
        [[ -n $current ]] || exit 0
        order=-n
        if [[ $1 == prev ]]; then order=-rn; fi
        target=$("$aero" list-workspaces --monitor "$monitor" --empty no --format '%{workspace}' |
            LC_ALL=C sort "$order" |
            awk -v cur="$current" -v direction="$1" '
                /^[0-9]+$/ {
                    if (first == "") first = $0
                    if (chosen == "" && (direction == "next" ? $0+0 > cur+0 : $0+0 < cur+0)) chosen = $0
                }
                END { print (chosen == "" ? first : chosen) }')
        if [[ -n $target && $target != "$current" ]]; then
            "$aero" workspace "$target"
        fi
        ;;
    overview)
        windows=$("$aero" list-windows --all --format 'A|%{workspace}|%{app-name}')
        spaces=$("$aero" list-workspaces --all --format 'W|%{monitor-id}|%{workspace}|%{workspace-is-visible}|%{workspace-is-focused}|%{monitor-name}' |
            LC_ALL=C sort -t'|' -k2,2n -k3,3n)
        message=$(printf '%s\n' "$windows" "$spaces" | awk -F'|' '
            $1 == "A" {
                if (!seen[$2,$3]++) apps[$2] = apps[$2] (apps[$2] ? " · " : "") $3
            }
            $1 == "W" {
                if (monitor != $2) {
                    if (monitor != "") print ""
                    monitor = $2
                    print $6
                }
                print ($5 == "true" ? "◆ " : ($4 == "true" ? "● " : "    ")) $3 "   " (apps[$3] ? apps[$3] : "—")
            }')
        if [[ -n $message ]]; then
            osascript -e 'on run argv' \
                -e 'display dialog (item 1 of argv) with title "AeroSpace    ◆ 焦点    ● 可见" buttons {"关闭"} default button 1 cancel button 1' \
                -e 'end run' -- "$message"
        fi
        ;;
    *)
        echo "Usage: $0 next|prev|overview" >&2
        exit 2
        ;;
esac
