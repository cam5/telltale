#!/bin/sh
# Checks that m1-session.sh and target-session.sh leave nothing they should not. m1-session.sh records nothing after a failed build or a hidden fixture, and leaves no video behind when
# the fixture stops early or the checks fail or are interrupted. Stand-ins replace swift, the recorder, the fixture and
# the overlay check: nothing is captured and no window opens. Needs mpv and VLC installed, as m1-session.sh does.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; fail=0
mkdir -p "$T/bin" "$T/repo/scripts" "$T/build/release"; cp "$HERE/m1-session.sh" "$T/repo/scripts/"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$1"; chmod +x "$1"; }
stub "$T/bin/swift" '[ "$CASE" != nobuild ]'
stub "$T/bin/ffprobe" 'echo stub'
stub "$T/bin/lsof" ':'
: > "$T/repo/scripts/session-summary.py"
stub "$T/build/release/synth" '[ "$CASE" = hidden ] && exit 1
touch "$2/up"; while [ ! -e "$2/go" ]; do sleep 0.1; done
[ "$CASE" = early ] && exit 1
while [ ! -e "$2/stop" ]; do sleep 0.1; done'
stub "$T/build/release/telltale" 'mkdir -p "$3"; : > "$3/video.mp4"; touch "$T/recorded"; echo "recording to $3" >&2
[ "$CASE" = early ] && exec sleep 5; sleep 1'
stub "$T/repo/scripts/overlay-check.sh" 'mkdir -p "$2"; : > "$2/cfr.mp4"
[ "$CASE" = checkfail ] && exit 1
[ "$CASE" = interrupt ] && kill -TERM $PPID
:'
for CASE in ok nobuild hidden early checkfail interrupt; do
  export CASE T; rm -rf "$T/home" "$T/recorded"; mkdir -p "$T/home"
  HOME=$T/home TELLTALE_BUILD=$T/build PATH=$T/bin:$PATH sh "$T/repo/scripts/m1-session.sh" "$T/home/out" > "$T/$CASE.log" 2>&1; rc=$?
  left=$(find "$T/home" -name '*.mp4' | wc -l | tr -d ' ')
  case $CASE in nobuild|hidden) rec=no;; *) rec=yes;; esac; got=no; [ -e "$T/recorded" ] && got=yes
  case $CASE in ok) want=0;; *) want=1;; esac; [ $rc -ne 0 ] && rc=1
  if [ $rc = $want ] && [ $left = 0 ] && [ $got = $rec ]; then echo "pass $CASE"
  else echo "FAIL $CASE: exit $rc (want $want), videos left $left, recorded $got (want $rec)"; cat "$T/$CASE.log"; fail=1; fi
done

# target-session.sh: no video left and nothing recorded unless the fixture came up; the check's verdict is the exit code.
cp "$HERE/target-session.sh" "$HERE/target-check.py" "$T/repo/scripts/"
stub "$T/build/release/axsession" '[ "$CASE" = hidden ] && exit 1
touch "$2/up"; while [ ! -e "$2/go" ]; do sleep 0.1; done
[ "$CASE" = early ] && exit 1
t="{\"role\":\"AXButton\",\"title\":\"7\",\"app\":\"A\",\"window\":\"W\"}"
echo "{\"type\":\"mouse.click\",\"x\":1,\"y\":2,\"target\":$t}" > "$1"
touch "$2/done"; while [ ! -e "$2/stop" ]; do sleep 0.1; done'
stub "$T/build/release/telltale" 'mkdir -p "$3"; : > "$3/video.mp4"; touch "$T/recorded"; echo "recording to $3" >&2
t="{\"role\":\"AXButton\",\"title\":\"7\",\"app\":\"A\",\"window\":\"W\"}"; [ "$CASE" = mismatch ] && t=null
echo "{\"type\":\"mouse.click\",\"pos\":{\"x\":1,\"y\":2},\"target\":$t}" > "$3/ledger.jsonl"
exec sleep 2'   # a background job here cannot be sent INT, so the stand-in ends by itself
for CASE in ok nobuild hidden early mismatch; do
  export CASE T; rm -rf "$T/home" "$T/recorded"; mkdir -p "$T/home"
  HOME=$T/home TELLTALE_BUILD=$T/build PATH=$T/bin:$PATH sh "$T/repo/scripts/target-session.sh" "$T/home/out" > "$T/$CASE.log" 2>&1; rc=$?
  left=$(find "$T/home" -name '*.mp4' | wc -l | tr -d ' ')
  case $CASE in nobuild|hidden) rec=no;; *) rec=yes;; esac; got=no; [ -e "$T/recorded" ] && got=yes
  case $CASE in ok) want=0;; *) want=1;; esac; [ $rc -ne 0 ] && rc=1
  if [ $rc = $want ] && [ $left = 0 ] && [ $got = $rec ]; then echo "pass targets $CASE"
  else echo "FAIL targets $CASE: exit $rc (want $want), videos left $left, recorded $got (want $rec)"; cat "$T/$CASE.log"; fail=1; fi
done
exit $fail
