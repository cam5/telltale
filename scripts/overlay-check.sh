#!/bin/sh
# M1 overlay check. For each overlay click, the frame offset to the visible click (white flash) in the video, as
# rendered by VLC's own subtitle renderer (transcode with soverlay, headless). mpv: use the same ledger/ass by eye
# or add a renderer here once mpv is installed (not installed on the target Mac; this ffmpeg has no libass).
# usage: scripts/overlay-check.sh SESSION_DIR [WORK_DIR]
# The video is first resampled to a constant 30 fps, so offsets are in 30 fps frames.
set -e
S=$1; W=${2:-$HOME/Library/Caches/telltale/overlay-check}; mkdir -p "$W"
B=${TELLTALE_BUILD:-$HOME/Library/Caches/telltale/build}/release; HERE=$(cd "$(dirname "$0")" && pwd)
VLC=$(command -v vlc || echo /opt/homebrew/bin/vlc)
read VW VH <<EOF2
$(python3 -I -c "import json;v=json.load(open('$S/manifest.json'))['video'];print(v['width'],v['height'])")
EOF2
ffmpeg -v error -y -i "$S/video.mp4" -an -vf fps=30 -c:v libx264 -crf 18 -pix_fmt yuv420p "$W/cfr.mp4"
rm -f "$W/vlc.avi"
"$VLC" -I dummy --avcodec-hw=none --no-audio --no-loop --no-repeat --play-and-stop --sub-file="$S/overlay.ass" "$W/cfr.mp4" \
  --sout "#transcode{vcodec=mp4v,vb=8000,fps=30,soverlay}:std{access=file,mux=avi,dst=$W/vlc.avi}" >"$W/vlc.log" 2>&1 &
P=$!; last=-1; same=0; n=0
while kill -0 $P 2>/dev/null; do   # VLC does not exit by itself in sout mode: stop when the file stops growing
  sleep 2; n=$((n + 1)); [ $n -gt 400 ] && { kill $P; echo "VLC did not finish in 800 s" >&2; break; }; sz=$(stat -f %z "$W/vlc.avi" 2>/dev/null || echo 0)
  if [ "$sz" = "$last" ] && [ "$sz" != 0 ]; then same=$((same + 1)); else same=0; fi
  last=$sz; if [ $same -ge 3 ]; then kill $P 2>/dev/null || true; wait $P 2>/dev/null || true; break; fi
done
ffmpeg -v error -y -i "$W/cfr.mp4" -f rawvideo -pix_fmt rgb24 - | "$B/overlaycheck" $VW $VH > "$W/direct.txt"
ffmpeg -v error -y -i "$W/vlc.avi" -vf fps=30 -f rawvideo -pix_fmt rgb24 - | "$B/overlaycheck" $VW $VH > "$W/vlc.txt"
python3 -I "$HERE/overlay-offsets.py" "$S/ledger.jsonl" "$W/direct.txt" "$W/vlc.txt"
if command -v mpv >/dev/null; then   # same ledger, rendered by mpv (libass) to JPEG frames, then the same detector
  rm -rf "$W/mpv"; mkdir -p "$W/mpv"
  mpv --no-config --really-quiet --no-audio --untimed --sub-file="$S/overlay.ass" --vo=image --vo-image-format=jpg \
    --vo-image-jpeg-quality=95 --vo-image-outdir="$W/mpv" "$W/cfr.mp4"
  ffmpeg -v error -y -framerate 30 -i "$W/mpv/%08d.jpg" -f rawvideo -pix_fmt rgb24 - | "$B/overlaycheck" $VW $VH > "$W/mpv.txt"
  echo "mpv:"; python3 -I "$HERE/overlay-offsets.py" "$S/ledger.jsonl" "$W/direct.txt" "$W/mpv.txt"; rm -rf "$W/mpv"
fi
