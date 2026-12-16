# Compares the targets in a ledger with what the fixture read from the app just before each press.
# usage: target-check.py TRUTH_JSONL LEDGER_JSONL     exit 1 unless every press has a matching, complete target
import json, sys
truth = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
ledger = [e for e in map(json.loads, open(sys.argv[2])) if e["type"] in ("mouse.click", "mouse.doubleclick", "mouse.drag")]
full = ok = 0
for i in range(max(len(truth), len(ledger))):
    w = truth[i] if i < len(truth) else None
    g = ledger[i] if i < len(ledger) else None
    t = g and g.get("target")
    # Menu bar and menu items are in no window, so theirs is null.
    complete = bool(t and t["role"] and t["title"] and t["app"] and (t["window"] or t["role"].startswith("AXMenu")))
    same = bool(w and g and w["type"] == g["type"] and abs(w["x"] - g["pos"]["x"]) <= 1 and abs(w["y"] - g["pos"]["y"]) <= 1 and t == w["target"])
    full += complete
    ok += same and complete
    if not (same and complete):
        print(f"press {i + 1}: expected {w and (w['type'], w['target'])}; ledger {g and (g['type'], t)}")
print(f"targets: {len(truth)} presses expected, {len(ledger)} in the ledger, {full} complete, {ok} complete and as expected")
sys.exit(0 if ok == len(truth) == len(ledger) else 1)
