#!/bin/sh
# Makes the self-signed code-signing certificate Telltale.app is signed with, once, in a keychain of its own
# (~/Library/Keychains/telltale-signing.keychain-db). It is not added to the search list, the login keychain is not
# touched, and nothing needs a password prompt or a click. The key signs only this app on this Mac.
set -eu
KC="${TELLTALE_KEYCHAIN:-$HOME/Library/Keychains/telltale-signing.keychain-db}"
KCPASS="${TELLTALE_KEYCHAIN_PASS:-$HOME/Library/Keychains/telltale-signing.pass}"
NAME="Telltale Local Signing"
[ ! -f "$KC" ] || { echo "$KC exists; delete it first to make a new identity (grants then need giving again)" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
umask 077
openssl rand -hex 24 > "$KCPASS"
cat > "$T/c.cnf" <<CNF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$NAME
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
CNF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout "$T/k.pem" -out "$T/c.pem" -config "$T/c.cnf" 2>/dev/null
# -legacy: the macOS keychain cannot read the PKCS#12 encryption OpenSSL 3 uses by default.
openssl pkcs12 -export -legacy -inkey "$T/k.pem" -in "$T/c.pem" -name "$NAME" -passout pass:tmp -out "$T/i.p12" 2>/dev/null \
  || openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -name "$NAME" -passout pass:tmp -out "$T/i.p12"
security create-keychain -p "$(cat "$KCPASS")" "$KC"
security set-keychain-settings "$KC"            # never auto-lock
security unlock-keychain -p "$(cat "$KCPASS")" "$KC"
security import "$T/i.p12" -k "$KC" -P tmp -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$(cat "$KCPASS")" "$KC" >/dev/null
echo "made $NAME in $KC"
