#!/bin/sh
# TEL-6 test session: records `axsession` driving Calculator (about 40 seconds; black window over the main display,
# Calculator in front, synthetic mouse input; no mic), checks every click and drag against the element the fixture read
# before pressing, and deletes the video. Do not touch the mouse or keyboard while it runs. Calculator must be closed.
# Needs Screen Recording, Input Monitoring and Accessibility for the terminal app. Output stays outside the repo.
# usage: scripts/target-session.sh [OUT_DIR]   (default ~/Library/Caches/telltale/TEL-6/session)
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd); C=$HOME/Library/Caches/telltale; O=${1:-$C/TEL-6/session}
export TELLTALE_BUILD=${TELLTALE_BUILD:-$C/TEL-6/build}
BUILD=$(swift build -c release --scratch-path "$TELLTALE_BUILD" --package-path "$HERE" 2>&1) || { echo "$BUILD" | tail -20 >&2; echo "build failed; nothing recorded" >&2; exit 1; }
B=$TELLTALE_BUILD/release; mkdir -p "$(dirname "$O")"; rm -rf "$O" "$O.ctl"; mkdir -p "$O.ctl"
R=; "$B/axsession" "$O.truth.jsonl" "$O.ctl" 2> "$O.fixture.log" &
S=$!
# Whatever ends this script, stop the recorder before the fixture's windows go, and leave no video.
cleanup() { [ -n "$R" ] && kill -INT $R 2>/dev/null && wait $R 2>/dev/null; R=; touch "$O.ctl/stop"; wait $S 2>/dev/null || true; }
trap 'cleanup; rm -f "$O/video.mp4"' EXIT; trap 'exit 1' INT TERM HUP
i=0; until [ -e "$O.ctl/up" ]; do i=$((i + 1)); [ $i -lt 150 ] && kill -0 $S 2>/dev/null || { cat "$O.fixture.log" >&2; echo "fixture did not come up; nothing recorded" >&2; exit 1; }; sleep 0.1; done
"$B/telltale" record --out "$O" --no-mic --duration 150 2> "$O.log" &
R=$!
until grep -q 'recording to' "$O.log" 2>/dev/null; do kill -0 $R 2>/dev/null || { cat "$O.log"; exit 1; }; sleep 0.2; done
touch "$O.ctl/go"
until [ -e "$O.ctl/done" ]; do
  kill -0 $S 2>/dev/null || { cat "$O.fixture.log" >&2; echo "fixture stopped early: stopping the recorder and deleting the video" >&2; exit 1; }
  kill -0 $R 2>/dev/null || { cat "$O.log" >&2; echo "recorder stopped early" >&2; exit 1; }
  sleep 0.2
done
cleanup; trap - EXIT; rm -f "$O/video.mp4"; rm -rf "$O.ctl"
{
  grep -E '^(targets:|done:)' "$O.log" || cat "$O.log"
  python3 -I "$HERE/scripts/target-check.py" "$O.truth.jsonl" "$O/ledger.jsonl" && echo PASS || echo FAIL
} | tee "$O.results.txt"
echo "video deleted; numbers in $O.results.txt"
grep -q '^PASS$' "$O.results.txt"
