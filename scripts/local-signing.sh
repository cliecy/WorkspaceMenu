#!/bin/sh
# Creates a self-signed code signing identity in the login keychain for local builds.
#
# macOS ties privacy permissions such as Accessibility to an app's code signature. An ad-hoc signature
# changes with every build, so each rebuild needs the permission again. A build signed with this
# identity keeps the same designated requirement, so the permission survives rebuilds.
# bundle.sh uses the identity automatically when it exists. Run once per Mac.
set -eu

name="WorkspaceMenu Local Signing"
keychain="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
    echo "The identity \"$name\" already exists."
    exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
password=$(openssl rand -hex 16)

cat >"$work/cert.conf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/cert.conf" \
    -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
# macOS only imports PKCS#12 files that use the older algorithms.
openssl pkcs12 -export -legacy -inkey "$work/key.pem" -in "$work/cert.pem" -name "$name" \
    -out "$work/identity.p12" -passout "pass:$password" 2>/dev/null \
    || openssl pkcs12 -export -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
        -inkey "$work/key.pem" -in "$work/cert.pem" -name "$name" \
        -out "$work/identity.p12" -passout "pass:$password"
# Let codesign use the private key without asking.
security import "$work/identity.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign >/dev/null
echo "Created \"$name\" in the login keychain. Builds are now signed with it."
