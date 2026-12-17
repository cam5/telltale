#!/bin/sh
# Marks the Telltale signing certificate as trusted for code signing, for this user. Run once, by Cameron, in Terminal:
# macOS asks for the login password (or Touch ID) because it changes trust settings. codesign will not use an untrusted
# certificate. Only this one certificate is trusted, and only for code signing.
set -eu
KC="${TELLTALE_KEYCHAIN:-$HOME/Library/Keychains/telltale-signing.keychain-db}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
security find-certificate -c "Telltale Local Signing" -p "$KC" > "$T/c.pem"
security add-trusted-cert -p codeSign -k "$KC" "$T/c.pem"
security find-identity -p codesigning -v "$KC"
