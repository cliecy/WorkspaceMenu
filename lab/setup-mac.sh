#!/bin/bash
# Prepares a THROWAWAY hosted Mac for the switch lab: reports what it is, and allows the given bundle ids
# Accessibility and Screen Recording by writing the privacy databases. Refuses to run anywhere else.
#   setup-mac.sh report
#   setup-mac.sh allow <app bundle path>...
#   setup-mac.sh forget <bundle id>
#   setup-mac.sh settings
set -euo pipefail
if [[ ${GITHUB_ACTIONS:-} != true || ${RUNNER_ENVIRONMENT:-} != github-hosted ]]; then
    echo "This changes privacy settings. It only runs on a GitHub-hosted runner." >&2
    exit 1
fi

system_db="/Library/Application Support/com.apple.TCC/TCC.db"
# macOS 27 keeps the user's database in a protected container; tccd has the one in use open.
user_db() {
    local old="$HOME/Library/Application Support/com.apple.TCC/TCC.db" found
    found=$(sudo lsof -c tccd -Fn 2>/dev/null | sed -n 's/^n//p' | grep '/ProtectedSystem/.*TCC\.db$' | sort -u | head -1 || true)
    [[ -n $found ]] || found=$(sudo find /private/var/containers/Data/ProtectedSystem -name TCC.db 2>/dev/null | head -1 || true)
    if [[ -n $found ]]; then echo "$found"; elif sudo test -f "$old"; then echo "$old"; fi
}

case ${1:?} in
    report)
        sw_vers
        sysctl -n machdep.cpu.brand_string hw.ncpu hw.memsize
        csrutil status || true
        echo "Console user: $(stat -f %Su /dev/console), running as: $(whoami)"
        system_profiler SPDisplaysDataType | sed 's/^/  /'
        echo "Reduce Motion: $(defaults read com.apple.universalaccess reduceMotion 2>/dev/null || echo unset)"
        echo "User database: $(user_db)"
        sudo sqlite3 "$system_db" "select service, client, auth_value from access where service in ('kTCCServiceAccessibility','kTCCServiceScreenCapture','kTCCServicePostEvent');" || true
        ;;
    allow)
        shift
        for app in "$@"; do
            id=$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")
            # The code requirement ties the entry to this copy, as System Settings does.
            codesign -d -r- "$app" 2>/dev/null | sed -n 's/^\(# \)\{0,1\}designated => //p' > /tmp/lab-req.txt
            csreq=NULL
            if csreq -r- -b /tmp/lab-req.bin < /tmp/lab-req.txt; then csreq="X'$(xxd -p /tmp/lab-req.bin | tr -d '\n')'"; fi
            for db in "$system_db" "$(user_db)"; do
                for service in kTCCServiceAccessibility kTCCServiceScreenCapture kTCCServicePostEvent kTCCServiceListenEvent; do
                    sudo sqlite3 "$db" "insert or replace into access
                        (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier, flags, last_modified)
                        values ('$service', '$id', 0, 2, 4, 1, $csreq, 'UNUSED', 0, strftime('%s','now'));"
                done
            done
            echo "Allowed $id"
        done
        sudo killall tccd 2>/dev/null || true
        ;;
    forget)
        for db in "$system_db" "$(user_db)"; do sudo sqlite3 "$db" "delete from access where client = '${2:?}';"; done
        sudo killall tccd 2>/dev/null || true
        ;;
    settings)
        # The runner image turns motion off. A Mac in use has it on, and AppKit's window animation is what we measure.
        defaults write com.apple.universalaccess reduceMotion -bool false
        defaults write com.apple.universalaccess reduceTransparency -bool false
        # The Dock changes its height with every app that starts, and with it the area for windows.
        defaults write com.apple.dock autohide -bool true
        killall cfprefsd Dock 2>/dev/null || true
        caffeinate -dimsu -t 20000 >/dev/null 2>&1 &
        disown
        ;;
esac
