#!/bin/sh
# M1 test session: records the synth fixture (2 minutes, covers the whole main display) and runs the overlay check.
# Needs Screen Recording, Input Monitoring and Microphone for the terminal app. Output stays outside the repo.
# usage: scripts/m1-session.sh [OUT_DIR]   (default ~/Library/Caches/telltale/m1/session-synth)
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd); C=$HOME/Library/Caches/telltale; O=${1:-$C/m1/session-synth}
export TELLTALE_BUILD=${TELLTALE_BUILD:-$C/build}
swift build -c release --scratch-path "$TELLTALE_BUILD" --package-path "$HERE" 2>&1 | tail -2
B=$TELLTALE_BUILD/release; mkdir -p "$(dirname "$O")"; rm -rf "$O"
"$B/telltale" record --out "$O" --duration 126 2> "$O.log" &
R=$!
until grep -q 'recording to' "$O.log" 2>/dev/null; do kill -0 $R 2>/dev/null || { cat "$O.log"; exit 1; }; sleep 0.5; done
: > "$O.net"; ( while kill -0 $R 2>/dev/null; do lsof -nP -i -a -p $R >> "$O.net" 2>/dev/null; sleep 2; done ) &
"$B/synth" "$O.truth.jsonl" 120
wait $R || true
cat "$O.log"; echo "network: $(grep -vc '^COMMAND' "$O.net") socket lines for the recorder over the run"
"$HERE/scripts/overlay-check.sh" "$O" "$C/m1/overlay-work"
