#!/bin/sh
# Audio-only run for the stopped-engine check: records the mic for SECONDS (default 600) with no screen and no input
# capture, prints the manifest's audio section, and deletes the audio. usage: scripts/mic-run.sh [SECONDS] [NAME]
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd); C=$HOME/Library/Caches/telltale; T=${1:-600}; O=$C/m1/mic-${2:-run}
export TELLTALE_BUILD=${TELLTALE_BUILD:-$C/build}
swift build -c release --scratch-path "$TELLTALE_BUILD" --package-path "$HERE" 2>&1 | tail -1
rm -rf "$O"; "$TELLTALE_BUILD/release/telltale" record --no-screen --out "$O" --duration "$T"
python3 -I -c "import json;m=json.load(open('$O/manifest.json'));print(json.dumps(m['audio'],indent=1))"
rm -f "$O/video.mp4"
