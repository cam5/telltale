"""Compare transcript.json with truth.json ([[start_ms, end_ms], ...]); print the error per sentence and the maximum.
Exit 1 if the sentence count differs or any error is over the limit (default 200 ms)."""
import json, sys
truth = json.load(open(sys.argv[1])); got = json.load(open(sys.argv[2]))["segments"]
limit = int(sys.argv[3]) if len(sys.argv) > 3 else 200
if len(truth) != len(got):
    print(f"expected {len(truth)} sentences, got {len(got)}: {[g['text'] for g in got]}"); sys.exit(1)
worst = 0
for n, ((ts, te), g) in enumerate(zip(truth, got), 1):
    es, ee = g["start_ms"] - ts, g["end_ms"] - te
    worst = max(worst, abs(es), abs(ee))
    print(f"{n}: start {es:+5d} ms  end {ee:+5d} ms  {g['text']}")
print(f"max error {worst} ms (limit {limit})")
sys.exit(0 if worst <= limit else 1)
