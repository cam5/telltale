# What the report needs from one session besides the overlay: requested against actual time, the manifest's audio,
# tap and pause fields, and how late the fixture's steps fired.
# usage: session-summary.py SESSION_DIR REQUESTED_SECONDS RECORDER_LOG FIXTURE_LOG
import json, re, sys
d, requested, log, synth = sys.argv[1], float(sys.argv[2]), open(sys.argv[3]).read(), open(sys.argv[4]).read()
m = json.load(open(d + "/manifest.json"))
v, a = m["video"], m["audio"]
print(f"requested --duration {requested:.0f} s; manifest video.duration_ms {v['duration_ms']}, start_offset_ms {v['start_offset_ms']:.0f}, frames {v['frames']}, dropped {v['dropped_writer_not_ready']}")
print("recorder:", next((l for l in log.splitlines() if l.startswith("duration stop:")), "no duration stop line"))
late = [(float(f) - float(s), float(s)) for s, f in re.findall(r"scheduled ([\d.]+) s, fired ([\d.]+) s", synth)]
if late: print(f"fixture: {len(late)} steps, latest {max(late)[0]:.3f} s late (the step at {max(late)[1]} s)")
print("audio:", json.dumps({k: a[k] for k in ("received_ms", "recorded_span_ms", "ended_early", "buffers_not_accepted", "incidents")}))
print("event_tap_incidents:", json.dumps(m["event_tap_incidents"]))
print("pauses (ms):", [p["end_ms"] - p["start_ms"] for p in m["pauses"]])
print("secure_input_keys_dropped:", m["privacy"]["secure_input_keys_dropped"])
led = [json.loads(l) for l in open(d + "/ledger.jsonl")]
print("ledger events:", len(led), "; typed while paused or under secure input found:",
      any(w in (e.get("text") or "") for e in led for w in ("unseen", "secret")))
