#!/bin/bash
# Sign a verified tag CI artifact offline. Never fall back to an ad-hoc identity.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    release) name="WorkspaceMenu Release Signing" ;;
    local) name="WorkspaceMenu Local Signing" ;;
    *) echo "Usage: $0 release|local" >&2; exit 2 ;;
esac
# CI passes a temporary keychain; on a Mac the login keychain is used.
keychain="${SIGNING_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
release=9C1AFBA6BB396645AD2CF73EE671CE410F6FA631BF14D8D0AC5ECF6F55F0597C
# Read each certificate's fingerprints with openssl, so the lookup does not depend on how `security`
# prints hashes. The SHA-1 fingerprint names the identity for codesign.
fingerprints() {
    local pem="" line
    while IFS= read -r line; do
        pem+="$line"$'\n'
        if [[ $line == "-----END CERTIFICATE-----" ]]; then
            printf '%s %s\n' \
                "$(openssl x509 -noout -fingerprint -sha256 <<<"$pem" | sed 's/.*=//; s/://g')" \
                "$(openssl x509 -noout -fingerprint -sha1 <<<"$pem" | sed 's/.*=//; s/://g')"
            pem=""
        fi
    done
}
if [[ $1 == release ]]; then
    # The release identity is the one with the pinned fingerprint, whatever it is called.
    found=$(security find-certificate -a -p "$keychain" | fingerprints | awk -v want="$release" '$1 == want {print $2}' | sort -u)
    [[ -n $found ]] || { echo "Restore the original release identity before signing: no certificate with SHA-256 $release in $keychain." >&2; exit 1; }
else
    found=$(security find-certificate -a -p -c "$name" "$keychain" | fingerprints | awk '{print $2}' | sort -u)
fi
identity=$found
[[ $identity =~ ^[A-F0-9]{40}$ ]] || { echo "Expected one $name identity in $keychain, found $(grep -c . <<<"$identity")" >&2; exit 1; }
source_version=$(plutil -extract CFBundleShortVersionString raw WorkspaceMenu/Info.plist)
version=${WORKSPACEMENU_VERSION:-$source_version}  # set for a test version, see scripts/build.sh
minimum=$(plutil -extract LSMinimumSystemVersion raw WorkspaceMenu/Info.plist)
# A release only ever has the number in Info.plist, so an unreleased build is not found here.
[[ $1 == release ]] || version=$(bash scripts/version.sh "$version")
zip="WorkspaceMenu-$version-macOS$minimum-arm64.zip"
out="$PWD/build/$1-$version"
cd build/ci
[[ $(shasum -a 256 "$zip") == "$(cat "$zip.sha256")" ]] || { echo "Bad checksum" >&2; exit 1; }
stage=$(mktemp -d "$PWD/sign.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto -x -k "$zip" "$stage"
cd "$stage"
app=WorkspaceMenu.app
contents="$app/Contents"
license="$contents/Resources/AeroSpace/legal/LICENSE.txt"
[[ $(find "$app" -type l) == "$license" && $(readlink "$license") == ../LICENSE.txt ]] || { echo "Unexpected bundle links" >&2; exit 1; }
codesign --verify --deep --strict --all-architectures "$app"
sed "s|<string>$source_version</string>|<string>$version</string>|" ../../../WorkspaceMenu/Info.plist \
    | cmp - "$contents/Info.plist"
sign() {
    codesign --force --keychain "$keychain" --sign "$identity" --timestamp=none "$1"
    codesign --verify --strict --all-architectures -R="certificate leaf = H\"$identity\"" "$1"
}
for lib in "$contents"/Frameworks/*.dylib; do
    if [[ -f "$lib" ]]; then sign "$lib"; fi
done
sign "$contents/Helpers/aerospace"
sign "$app"
codesign --verify --deep --strict --all-architectures "$app"
bash ../../../scripts/package.sh "$stage"
mkdir -p "$out"
mv "$zip" "$zip.sha256" "$out/"
echo "Signed $out/$zip with $name ($identity)"
