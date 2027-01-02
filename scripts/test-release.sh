#!/bin/sh
# Tests scripts/release.sh with stand-ins for the build, the keychain and Apple's tools: no certificate, no network,
# nothing signed. Checks the plain messages for a missing identity or profile, and that only an accepted, clean
# build leaves a zip whose SHA-256 matches.
set -eu
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo/scripts" "$T/repo/app" "$T/bin"
cp scripts/release.sh "$T/repo/scripts/"
cp app/Info.plist app/Telltale.entitlements "$T/repo/app/"
cat > "$T/repo/scripts/assemble-app.sh" <<'STUB'
#!/bin/sh
mkdir -p "$1/Contents/MacOS" "$1/Contents/Resources"
cp "$(dirname "$0")/../app/Info.plist" "$1/Contents/"
echo "app ${LEAK:+$HOME/src}" > "$1/Contents/MacOS/Telltale"; echo cli > "$1/Contents/Resources/whisper-cli"
STUB
chmod +x "$T/repo/scripts/"*.sh
git -C "$T/repo" init -q
git -C "$T/repo" add -A
git -C "$T/repo" -c user.name=t -c user.email=t@example.invalid commit -qm t

stub() { { echo '#!/bin/sh'; cat; } > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
stub security <<'STUB'
[ -z "${NO_IDENTITY:-}" ] && echo '  1) ABCDEF "Developer ID Application: Someone (TEAM)"'
echo '     valid identities found'
STUB
stub xcrun <<'STUB'
case "$1 $2" in
  "notarytool history") [ -z "${NO_PROFILE:-}" ] || { echo "No Keychain password item found" >&2; exit 69; } ;;
  "notarytool submit") echo "{\"id\":\"1\",\"status\":\"${STATUS:-Accepted}\"}" ;;
esac
STUB
stub codesign <<'STUB'
echo "$*" >> "$CODESIGN_LOG"
STUB
stub lipo <<'STUB'
echo arm64
STUB
stub spctl <<'STUB'
exit 0
STUB

export PATH="$T/bin:$PATH" TELLTALE_RELEASE_OUT="$T/out" CODESIGN_LOG="$T/codesign.log" TELLTALE_RELEASE_IDENTITY=
fail() { echo "FAIL: $1" >&2; cat "$T/log" >&2; exit 1; }
refuses() { # <what the message must say> <env assignment>
  ! env "$2" "$T/repo/scripts/release.sh" > "$T/log" 2>&1 || fail "succeeded with $2"
  grep -q "$1" "$T/log" || fail "no message '$1' with $2"
  [ ! -e "$T/out" ] || fail "left output with $2"
}
refuses "no Developer ID Application identity" NO_IDENTITY=1
refuses "keychain profile 'telltale'" NO_PROFILE=1
refuses "names a path under" LEAK=1
refuses "did not accept the app (status: Invalid)" STATUS=Invalid
: > "$T/repo/untracked"; refuses "uncommitted changes" X=; rm "$T/repo/untracked"

: > "$CODESIGN_LOG"
"$T/repo/scripts/release.sh" > "$T/log" 2>&1 || fail "accepted release failed"
(cd "$T/out" && shasum -a 256 -c Telltale-0.1-arm64.zip.sha256 >/dev/null) || fail "checksum"
grep -q -- "--options runtime --timestamp .*whisper-cli" "$CODESIGN_LOG" || fail "whisper-cli not hardened"
grep -q -- "--options runtime --timestamp .*--entitlements" "$CODESIGN_LOG" || fail "app not hardened with entitlements"
echo "release.sh: ok"
