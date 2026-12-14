#!/bin/bash
# AeroSpace sends the current mode at subscription time and on every change.
set -u
export PATH="${PATH}:/opt/homebrew/bin:/usr/local/bin"
aero=${AEROSPACE_CLI:-aerospace}
karabiner=${KARABINER_CLI:-/Applications/Karabiner-Elements.app/Contents/Helpers/karabiner_cli}
if [[ -z ${KARABINER_CLI:-} && ! -x $karabiner ]]; then karabiner=karabiner_cli; fi
command -v "$karabiner" >/dev/null || exit 0

lock="${TMPDIR:-/tmp}/mpanda-workspaces-${UID}.lock"
shlock -p "$$" -f "$lock" || exit 0
set_state() {
    "$karabiner" --set-variables "{\"mpanda_aero\":$1}" >/dev/null || true
}
cleanup() {
    set_state 0
    rm -f "$lock"
}
trap cleanup EXIT
trap 'exit 0' INT TERM HUP

# Disabled mode omits the optional "mode" field in the one-line JSON event.
event='"_event"[[:space:]]*:[[:space:]]*"mode-changed"'
mode='"mode"[[:space:]]*:[[:space:]]*"'
while IFS= read -r line; do
    [[ $line =~ $event ]] || continue
    if [[ $line =~ $mode ]]; then set_state 1; else set_state 0; fi
done < <("$aero" subscribe mode-changed)
