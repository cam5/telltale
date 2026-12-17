#!/bin/sh
# Builds Telltale.app, signs it with a stable identity and installs it to ~/Applications.
# macOS keys Screen Recording, Input Monitoring, Microphone and Accessibility grants to the app's code requirement.
# An ad-hoc signature changes with every build, so macOS forgets the grants; a fixed certificate keeps the requirement
# the same (`identifier "io.github.cam5.telltale" and certificate leaf = H"<hash>"`).
# The certificate lives in its own keychain (scripts/make-signing-identity.sh), not in the login keychain.
# Build output goes outside the repo: TELLTALE_BUILD or ~/Library/Caches/telltale/build.
set -eu
cd "$(dirname "$0")/.."
BUILD="${TELLTALE_BUILD:-$HOME/Library/Caches/telltale/build}"
KC="${TELLTALE_KEYCHAIN:-$HOME/Library/Keychains/telltale-signing.keychain-db}"
KCPASS="${TELLTALE_KEYCHAIN_PASS:-$HOME/Library/Keychains/telltale-signing.pass}"
NAME="Telltale Local Signing"
DEST="${TELLTALE_APP_DEST:-$HOME/Applications}/Telltale.app"
[ -f "$KC" ] || { echo "no signing keychain: run scripts/make-signing-identity.sh first" >&2; exit 1; }

swift build -c release --scratch-path "$BUILD" --product TelltaleApp
STAGE="$BUILD/Telltale.app"
rm -rf "$STAGE"; mkdir -p "$STAGE/Contents/MacOS"
cp "$BUILD/release/TelltaleApp" "$STAGE/Contents/MacOS/Telltale"
cp app/Info.plist "$STAGE/Contents/Info.plist"
scripts/fetch-whisper-tools.sh "$STAGE/Contents/Resources" "$BUILD/whisper-tools"

security unlock-keychain -p "$(cat "$KCPASS")" "$KC"
codesign --force --sign "$NAME" --keychain "$KC" --identifier io.github.cam5.telltale.whisper-cli "$STAGE/Contents/Resources/whisper-cli"
codesign --force --sign "$NAME" --keychain "$KC" --identifier io.github.cam5.telltale "$STAGE"
codesign --verify --strict "$STAGE"

mkdir -p "$(dirname "$DEST")"
rm -rf "$DEST"; cp -R "$STAGE" "$DEST"
echo "installed $DEST"
codesign -d -r- "$DEST" 2>&1 | grep designated
