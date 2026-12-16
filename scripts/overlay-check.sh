#!/bin/sh
# M1 overlay check: one row per ledger mouse event, with the frame its flash appears and the frame its ring appears,
# as rendered by mpv and by VLC, for overlay.ass both raw (at the ledger time) and delayed (as the recorder writes it).
# mpv: --vo=image (libass). VLC: playback through its y4m video output (no window), which gave identical frames on two
# runs; its headless transcode did not. VLC plays in real time, three times: about 3 x the video's length.
# usage: scripts/overlay-check.sh SESSION_DIR [WORK_DIR]
# video.mp4 is measured as recorded, frame for frame, on its own timestamps (no resampled copy). A rendering counts only
# once its white flash is on the same frames as the file's, so that its n-th picture is the file's n-th frame.
# Needs a release build (TELLTALE_BUILD).
set -e
S=$(cd "$1" && pwd); W=${2:-$HOME/Library/Caches/telltale/overlay-check}; mkdir -p "$W"
B=${TELLTALE_BUILD:-$HOME/Library/Caches/telltale/build}/release; HERE=$(cd "$(dirname "$0")" && pwd)
VLC=${VLC:-/Applications/VLC.app/Contents/MacOS/VLC}
command -v mpv >/dev/null || { echo "mpv not found" >&2; exit 1; }; [ -x "$VLC" ] || { echo "VLC not found at $VLC" >&2; exit 1; }
SIZE=$(python3 -I -c "import json;v=json.load(open('$S/manifest.json'))['video'];print(v['width'],v['height'])")
ffprobe -v error -select_streams v -show_entries frame=pts_time -of csv=p=0 "$S/video.mp4" | tr -d , > "$W/pts.txt"
N=$(wc -l < "$W/pts.txt" | tr -d ' ')
ffprobe -v error -show_entries stream=codec_type,duration -of compact "$S/video.mp4"
"$B/overlaycheck" tracks "$S/video.mp4" > "$W/tracks.txt"
python3 -I "$HERE/overlay-offsets.py" tracks "$S/manifest.json" "$W/tracks.txt" "$W/pts.txt"
"$B/telltale" overlay "$S" --mouse-delay-ms 0 --out "$W/raw.ass"
"$B/telltale" overlay "$S" --out "$W/delayed.ass"
python3 -I "$HERE/overlay-offsets.py" regions "$S/ledger.jsonl" > "$W/regions.txt"
detect() { ffmpeg -v error "$@" -an -fps_mode passthrough -enc_time_base:v demux -frames:v "$N" -f rawvideo -pix_fmt rgb24 - | "$B/overlaycheck" $SIZE "$W/regions.txt"; }
whole() {   # all N frames, lined up with the file by the flash
  got=$(wc -l < "$1" | tr -d ' '); [ "$got" -eq "$N" ] || { echo "$1 has $got of $N frames" >&2; exit 1; }
  python3 -I "$HERE/overlay-offsets.py" aligned "$W/direct.txt" "$1"
}
detect -i "$S/video.mp4" > "$W/direct.txt"; whole "$W/direct.txt"
python3 -I "$HERE/overlay-offsets.py" flash "$S/ledger.jsonl" "$W/pts.txt" "$W/direct.txt"

for a in raw delayed; do
  rm -rf "$W/mpv"; mkdir -p "$W/mpv"
  mpv --no-config --really-quiet --no-audio --untimed --sub-file="$W/$a.ass" --vo=image --vo-image-format=jpg \
    --vo-image-jpeg-quality=95 --vo-image-outdir="$W/mpv" "$S/video.mp4"
  detect -framerate 30 -i "$W/mpv/%08d.jpg" > "$W/mpv-$a.txt"; whole "$W/mpv-$a.txt"; rm -rf "$W/mpv"
done
python3 -I "$HERE/overlay-offsets.py" table "$S/ledger.jsonl" "$W/pts.txt" mpv "$W/mpv-raw.txt" "$W/mpv-delayed.txt"

vlc_render() {   # $1 = raw|delayed, $2 = output. VLC does not exit by itself here, so it has a time limit.
  rm -f "$W/vlc.y4m"; mkfifo "$W/vlc.y4m"
  perl -e 'alarm shift; exec @ARGV' $((N / 30 + 20)) "$VLC" -I dummy --no-audio --codec=avcodec --avcodec-hw=none \
    --no-drop-late-frames --no-skip-frames --no-video-title-show --no-osd --sub-file="$W/$1.ass" \
    --vout=yuv --yuv-file="$W/vlc.y4m" --yuv-yuv4mpeg2 "$S/video.mp4" > "$W/vlc.log" 2>&1 &
  P=$!
  perl -e 'alarm shift; exec @ARGV' $((N / 30 + 40)) ffmpeg -v error -i "$W/vlc.y4m" -fps_mode passthrough -frames:v "$N" -f rawvideo -pix_fmt rgb24 - \
    | "$B/overlaycheck" $SIZE "$W/regions.txt" > "$2"
  kill $P 2>/dev/null || true; wait $P 2>/dev/null || true; rm -f "$W/vlc.y4m"; whole "$2"
}
vlc_render raw "$W/vlc-raw.txt"; vlc_render delayed "$W/vlc-delayed.txt"; vlc_render delayed "$W/vlc-delayed-again.txt"
python3 -I "$HERE/overlay-offsets.py" table "$S/ledger.jsonl" "$W/pts.txt" VLC "$W/vlc-raw.txt" "$W/vlc-delayed.txt"
if cmp -s "$W/vlc-delayed.txt" "$W/vlc-delayed-again.txt"; then echo "VLC: two renders of the delayed overlay are identical"
else echo "VLC: two renders of the delayed overlay DIFFER in $(diff "$W/vlc-delayed.txt" "$W/vlc-delayed-again.txt" | grep -c '^<') frames"
  python3 -I "$HERE/overlay-offsets.py" table "$S/ledger.jsonl" "$W/pts.txt" "VLC second render" "$W/vlc-raw.txt" "$W/vlc-delayed-again.txt"; fi
