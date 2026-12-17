#!/bin/sh
# TEL-21: does a command-line transcriber's output land within 200 ms of known sentence times?
# Builds a WAV from `say` sentences (synthetic voice) joined by silences of known length, runs
# `telltale transcribe` with the settings given, and compares transcript.json with the truth.
# Optional: GAP=seconds sets every silence; NOISE=amplitude (0.003 is about -50 dBFS) mixes white noise into the whole WAV.
# usage: transcribe-check.sh WORKDIR TELLTALE_BIN SETTINGS_JSON      (WORKDIR must be empty or new, under ~/Library/Caches/telltale)
set -eu
W=$1; T=$2; S=$3; HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$W/clips"; cd "$W"
i=0; : > list.txt; : > gaps.txt
while IFS='|' read -r gap text; do
  i=$((i+1)); say -o clips/$i.aiff "$text"
  # trim the voice's own lead-in and tail so the clip bounds are the speech bounds
  ffmpeg -loglevel error -y -i clips/$i.aiff -af "silenceremove=start_periods=1:start_threshold=-45dB,areverse,silenceremove=start_periods=1:start_threshold=-45dB,areverse" -ar 16000 -ac 1 clips/$i.wav
  gap=${GAP:-$gap}
  ffmpeg -loglevel error -y -f lavfi -i anullsrc=r=16000:cl=mono -t "$gap" clips/gap$i.wav
  echo "file 'clips/gap$i.wav'" >> list.txt; echo "file 'clips/$i.wav'" >> list.txt
  echo "$gap $(ffprobe -v error -show_entries format=duration -of csv=p=0 clips/$i.wav)" >> gaps.txt
done <<'TXT'
1.0|The quick brown fox jumps over the lazy dog.
2.5|Please open the settings menu and choose the second option.
0.8|Did you remember to save the file before closing the window?
3.2|Now I will click the blue button at the bottom of the page.
1.6|That worked, and the list updated right away.
TXT
ffmpeg -loglevel error -y -f concat -safe 0 -i list.txt -c copy narration.wav
if [ -n "${NOISE:-}" ]; then
  ffmpeg -loglevel error -y -i narration.wav -f lavfi -i "anoisesrc=r=16000:a=$NOISE:c=white" -filter_complex "amix=inputs=2:duration=first:normalize=0" -ac 1 -c:a pcm_s16le noisy.wav
  mv noisy.wav narration.wav
fi
# truth: start/end of every sentence in ms
python3 -I - <<'PY'
import json
t=0.0; out=[]
for l in open('gaps.txt'):
    g,d=map(float,l.split()); t+=g; out.append([round(t*1000),round((t+d)*1000)]); t+=d
json.dump(out,open('truth.json','w'))
PY
# a bundle with an empty ledger and a manifest with only what `transcribe` reads
mkdir -p bundle; : > bundle/ledger.jsonl
echo '{"anchor":{"wall_epoch_ms":1800000000000},"video":{"start_offset_ms":0}}' > bundle/manifest.json
"$T" transcribe bundle --wav narration.wav --settings "$S"
python3 -I "$HERE/align-check.py" truth.json bundle/transcript.json
