#!/bin/sh
# M1 test session: records the synth fixture (2 minutes, covers the whole main display), then prints ffprobe of the
# video, the manifest numbers and the overlay check, and deletes the video. Needs Screen Recording, Input Monitoring,
# Accessibility and Microphone for the terminal app. Output stays outside the repo.
# usage: scripts/m1-session.sh [OUT_DIR]   (default ~/Library/Caches/telltale/m1/session-synth)
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd); C=$HOME/Library/Caches/telltale; O=${1:-$C/m1/session-synth}; D=126
export TELLTALE_BUILD=${TELLTALE_BUILD:-$C/build}
swift build -c release --scratch-path "$TELLTALE_BUILD" --package-path "$HERE" 2>&1 | tail -2
command -v mpv >/dev/null && [ -x "${VLC:-/Applications/VLC.app/Contents/MacOS/VLC}" ] || { echo "mpv and VLC are needed; nothing recorded" >&2; exit 1; }
B=$TELLTALE_BUILD/release; mkdir -p "$(dirname "$O")"; rm -rf "$O" "$O.ctl"; mkdir -p "$O.ctl"
R=; "$B/synth" "$O.truth.jsonl" "$O.ctl" 120 2> "$O.synth.log" &
S=$!
# Whatever ends this script, stop the recorder before the fixture window goes: it must never record the real screen.
cleanup() { [ -n "$R" ] && kill -INT $R 2>/dev/null && wait $R 2>/dev/null; touch "$O.ctl/stop"; wait $S 2>/dev/null || true; }
trap 'cleanup; rm -f "$O/video.mp4"' EXIT; trap 'exit 1' INT TERM HUP   # an unfinished run keeps no video or audio
i=0; until [ -e "$O.ctl/up" ]; do i=$((i + 1)); [ $i -lt 100 ] && kill -0 $S 2>/dev/null || { echo "fixture window did not show" >&2; exit 1; }; sleep 0.1; done
"$B/telltale" record --out "$O" --duration $D 2> "$O.log" &
R=$!
until grep -q 'recording to' "$O.log" 2>/dev/null; do kill -0 $R 2>/dev/null || { cat "$O.log"; exit 1; }; sleep 0.2; done
touch "$O.ctl/go"
: > "$O.net"; ( while kill -0 $R 2>/dev/null; do lsof -nP -i -a -p $R >> "$O.net" 2>/dev/null; sleep 2; done ) &
while kill -0 $R 2>/dev/null; do
  kill -0 $S 2>/dev/null || { echo "fixture exited early: stopping the recorder and deleting the video" >&2; kill -INT $R; wait $R || true; rm -f "$O/video.mp4"; exit 1; }
  sleep 0.2
done
wait $R || { cat "$O.log"; exit 1; }
cleanup; trap - EXIT; R=
echo "Recording done, the screen is yours. Checking (about 8 minutes, no window, nothing more is captured)."
{
  cat "$O.log"
  echo "--- ffprobe video.mp4"
  ffprobe -v error -show_entries stream=codec_type,codec_name,width,height,start_time,duration,nb_frames:format=duration -of compact "$O/video.mp4"
  echo "--- session"
  python3 -I "$HERE/scripts/session-summary.py" "$O" $D "$O.log" "$O.synth.log"
  echo "network: $(grep -vc '^COMMAND' "$O.net") socket lines for the recorder over the run"
} 2>&1 | tee "$O.results.txt"
echo "--- overlay" | tee -a "$O.results.txt"
# On failure the picture stays (it shows only the fixture window) for a rerun of overlay-check.sh; the mic audio goes.
"$HERE/scripts/overlay-check.sh" "$O" "$C/m1/overlay-work" > "$O.overlay.txt" 2>&1 || {
  cat "$O.overlay.txt"; ffmpeg -v error -y -i "$O/video.mp4" -an -c:v copy "$O/silent.mp4" && mv "$O/silent.mp4" "$O/video.mp4" || rm -f "$O/video.mp4"
  echo "overlay check failed; picture only, if any, at $O/video.mp4" >&2; exit 1; }
tee -a "$O.results.txt" < "$O.overlay.txt"
rm -f "$O/video.mp4"; rm -rf "$O.ctl" "$O.overlay.txt"
echo "video deleted; numbers in $O.results.txt"
