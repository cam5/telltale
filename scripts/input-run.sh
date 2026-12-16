#!/bin/sh
# A chosen input that is not the system default, disconnected mid-session (TEL-14). About 30 s of screen, input and mic.
# Steps, with the lid closed (the built-in mic then records silence, which is what step 3 relies on):
#   1. Plug the USB webcam in. System Settings > Sound > Input: select anything but the webcam and the built-in mic
#      (the iPhone mic, or ZoomAudioDevice).
#   2. sh scripts/input-run.sh "Logitech Webcam C930e"
#   3. When it says "recording to", talk without stopping. At about 8 s set Sound > Input to "MacBook Pro Microphone":
#      the level stays up only if the recorder stayed on the webcam. At about 16 s unplug the webcam. Keep talking.
#   4. It stops by itself at 30 s. Plug the webcam back in and set Sound > Input as you like.
# Prints the manifest's audio section and the recorded level of each second, then deletes the video, audio and ledger.
# usage: scripts/input-run.sh INPUT [SECONDS]        INPUT: a UID or name from `telltale devices`
set -e
[ -n "$1" ] || { echo "usage: $0 INPUT [SECONDS]; INPUT is a UID or name from: telltale devices" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")/.." && pwd); C=$HOME/Library/Caches/telltale; O=$C/TEL-14/run
export TELLTALE_BUILD=${TELLTALE_BUILD:-$C/TEL-14/build}
swift build -c release --product telltale --scratch-path "$TELLTALE_BUILD" --package-path "$HERE" 2>&1 | tail -1
rm -rf "$O"
trap 'rm -f "$O/video.mp4" "$O/ledger.jsonl" "$O/overlay.ass" "$O/audio.wav"' EXIT
trap 'exit 130' INT TERM
"$TELLTALE_BUILD/release/telltale" record --input "$1" --out "$O" --duration "${2:-30}"
afconvert -f WAVE -d LEI16 "$O/video.mp4" "$O/audio.wav"
python3 -I - "$O" <<'PY'
import array, json, math, sys, wave
m = json.load(open(sys.argv[1] + "/manifest.json"))
print("audio:", json.dumps(m["audio"], indent=1, ensure_ascii=False))
print(f"video.duration_ms: {m['video']['duration_ms']}, frames: {m['video']['frames']}, ledger events: {m['ledger_events']}")
with wave.open(sys.argv[1] + "/audio.wav") as w:
    rate, n = w.getframerate(), w.getnchannels()
    print(f"audio track: {w.getnframes() / rate:.2f} s, {rate} Hz, {n} ch. RMS level of each second, dBFS:")
    levels = []
    while True:
        s = array.array("h", w.readframes(rate))
        if not s: break
        rms = math.sqrt(sum(x * x for x in s) / len(s)) / 32768
        levels.append(f"{20 * math.log10(rms):.0f}" if rms else "-inf")
print(" ".join(levels))
PY
