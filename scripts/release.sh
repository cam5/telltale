#!/bin/sh
# Makes the public download: Telltale.app signed with a Developer ID Application identity and the hardened runtime,
# notarized, stapled, zipped, with the zip's SHA-256. It publishes nothing and installs nothing.
#
#   scripts/release.sh               # the release
#   scripts/release.sh --local-test  # same build and signing with the local identity; no notarization, not for download
#
# Needs: a "Developer ID Application" certificate in the keychain, and a notarytool profile named telltale
# (xcrun notarytool store-credentials telltale). It uses the network (sources, Apple's timestamp and notary services).
# It builds the committed HEAD in a fresh folder under /private/tmp, so nothing uncommitted and no home folder path
# ends up in the binaries. Output: TELLTALE_RELEASE_OUT or ~/Library/Caches/telltale/release.
# TELLTALE_RELEASE_IDENTITY (a certificate's SHA-1) picks one when the keychain holds several.
set -eu
die() { echo "release: $1" >&2; exit 1; }
LOCAL=
case "${1:-}" in
  "") ;;
  --local-test) LOCAL=1 ;;
  *) die "unknown argument $1 (only --local-test)" ;;
esac
cd "$(dirname "$0")/.."
SRC=$(pwd)
OUT="${TELLTALE_RELEASE_OUT:-$HOME/Library/Caches/telltale/release}"
PROFILE=telltale

# Check everything that can be missing before the build, which takes minutes.
if [ -n "$LOCAL" ]; then
  KC="${TELLTALE_KEYCHAIN:-$HOME/Library/Keychains/telltale-signing.keychain-db}"
  KCPASS="${TELLTALE_KEYCHAIN_PASS:-$HOME/Library/Keychains/telltale-signing.pass}"
  [ -f "$KC" ] || die "no local signing keychain: run scripts/make-signing-identity.sh first"
  security unlock-keychain -p "$(cat "$KCPASS")" "$KC"
  ID="Telltale Local Signing"
else
  ID="${TELLTALE_RELEASE_IDENTITY:-}"
  if [ -z "$ID" ]; then
    IDS=$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/ {print $2}' | sort -u)
    [ -n "$IDS" ] || die "no Developer ID Application identity in the keychain. Make the certificate first (TEL-34); see docs/release.md."
    [ "$(echo "$IDS" | wc -l)" -eq 1 ] || die "several Developer ID Application identities: set TELLTALE_RELEASE_IDENTITY to one of: $(echo $IDS)"
    ID="$IDS"
  fi
  ERR=$(xcrun notarytool history --keychain-profile "$PROFILE" 2>&1 >/dev/null) \
    || die "cannot use the notarytool keychain profile '$PROFILE'. Make it with: xcrun notarytool store-credentials $PROFILE (see docs/release.md). notarytool said: $ERR"
fi
[ -z "$(git status --porcelain)" ] || die "uncommitted changes: commit them first, the release is built from HEAD"
COMMIT=$(git rev-parse HEAD)

WORK=$(mktemp -d /private/tmp/telltale-release.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
trap 'exit 1' INT TERM
mkdir "$WORK/src"
git archive -o "$WORK/src.tar" "$COMMIT"
tar -xf "$WORK/src.tar" -C "$WORK/src"

APP="$WORK/Telltale.app"
"$WORK/src/scripts/assemble-app.sh" "$APP" "$WORK/build"
! grep -rqaF "$HOME/" "$APP" || die "the built app names a path under $HOME"
ARCHS=$(lipo -archs "$APP/Contents/MacOS/Telltale")
[ "$(lipo -archs "$APP/Contents/Resources/whisper-cli")" = "$ARCHS" ] || die "whisper-cli is not built for $ARCHS"

# Inner code first. whisper-cli only reads a WAV file, so it gets the hardened runtime and no entitlement.
sign() {
  if [ -n "$LOCAL" ]; then codesign --force --options runtime --timestamp=none --sign "$ID" --keychain "$KC" "$@"
  else codesign --force --options runtime --timestamp --sign "$ID" "$@"; fi
}
sign --identifier io.github.cam5.telltale.whisper-cli "$APP/Contents/Resources/whisper-cli"
sign --identifier io.github.cam5.telltale --entitlements "$WORK/src/app/Telltale.entitlements" "$APP"
codesign --verify --strict --deep "$APP"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
NAME="Telltale-$VERSION-$(echo "$ARCHS" | tr ' ' '-')"
if [ -n "$LOCAL" ]; then
  NAME="$NAME-local-test"
else
  ditto -c -k --keepParent "$APP" "$WORK/submit.zip"
  # notarytool can exit 0 for a rejected submission, so read the status.
  RESULT=$(xcrun notarytool submit "$WORK/submit.zip" --keychain-profile "$PROFILE" --wait --output-format json) || true
  STATUS=$(printf '%s' "$RESULT" | plutil -extract status raw -o - - 2>/dev/null) || STATUS=unknown
  if [ "$STATUS" != Accepted ]; then
    echo "$RESULT" >&2
    SUB=$(printf '%s' "$RESULT" | plutil -extract id raw -o - - 2>/dev/null) && xcrun notarytool log "$SUB" --keychain-profile "$PROFILE" >&2 || true
    die "Apple did not accept the app (status: $STATUS)"
  fi
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl --assess --type execute -vv "$APP"
fi

ditto -c -k --keepParent "$APP" "$WORK/$NAME.zip"
(cd "$WORK" && shasum -a 256 "$NAME.zip" > "$NAME.zip.sha256")
mkdir -p "$OUT"
mv "$WORK/$NAME.zip" "$WORK/$NAME.zip.sha256" "$OUT/"
echo "built from $COMMIT"
echo "$OUT/$NAME.zip"
cat "$OUT/$NAME.zip.sha256"
