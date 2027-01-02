#!/bin/sh
# Builds Telltale.app, unsigned, at $1 from this source tree, with build output under $2.
# Shared by scripts/build-app.sh (local install) and scripts/release.sh (public download), which sign it.
set -eu
cd "$(dirname "$0")/.."
STAGE="$1"; BUILD="$2"
swift build -c release --scratch-path "$BUILD" --product TelltaleApp
rm -rf "$STAGE"; mkdir -p "$STAGE/Contents/MacOS"
cp "$BUILD/release/TelltaleApp" "$STAGE/Contents/MacOS/Telltale"
cp app/Info.plist "$STAGE/Contents/Info.plist"
scripts/fetch-whisper-tools.sh "$STAGE/Contents/Resources" "$BUILD/whisper-tools"
