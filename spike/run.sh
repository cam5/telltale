#!/bin/sh
# THROWAWAY (TEL-2). One command per harness. Needs TEL2 cache dir built by the engineer; Phase 2 only (permissions).
# usage: spike/run.sh events|audio|video [seconds|count]
C=${TEL2:-$HOME/Library/Caches/telltale/TEL-2}; P=$C/bin/probe; PY=$C/venv-oa/v/bin/python; S=$(cd "$(dirname "$0")" && pwd)
case "$1" in
 events) N=${2:-1000}; rm -rf $C/run-ev; mkdir -p $C/run-ev
   $P listen $C/run-ev/listen.jsonl $((N/5+30)) & LP=$!; sleep 1
   TEL2_ACCEPT_INJECTED=1 $PY -I $S/oa_events.py $C/run-ev/cap $P $N && wait $LP && cp $C/run-ev/cap-post.jsonl $C/run-ev/post.jsonl &&
   $PY -I $S/analyze_events.py $C/run-ev/post.jsonl $C/run-ev/listen.jsonl $C/run-ev/cap-oa.jsonl ;;
 audio) T=${2:-600}; $P audio $C/audio-swift.json $T & $PY -I $S/oa_audio.py $T; wait; cat $C/audio-swift.json ;;
 video) $P video $C/video-swift.json ${2:-60}; cat $C/video-swift.json ;;
esac
