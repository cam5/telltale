"""Fake bundles so the harness can be tested before real recordings exist. Not real data:
the 'video' is a few bytes, and the ledger carries each rubric fact as text."""
import json
from pathlib import Path


def make_stub(dest: Path, cases: dict[str, dict]) -> None:
    for cid, case in cases.items():
        d = dest / cid
        d.mkdir(parents=True, exist_ok=True)
        (d / "video.mp4").write_bytes(b"\x00\x00\x00\x18ftypmp42STUB")
        t0 = 1_797_489_900_000
        with (d / "ledger.jsonl").open("w") as f:
            for i, fact in enumerate(case["facts"]):
                f.write(json.dumps({"t_epoch_ms": t0 + i * 1000, "t_video_ms": i * 1000, "type": "speech.segment",
                                    "source": "os", "text": f"[{fact['id']}] {fact['text']}"}) + "\n")
        (d / "transcript.json").write_text(json.dumps({"segments": [{"start_ms": 0, "end_ms": 900, "text": "stub"}]}))
        (d / "overlay.ass").write_text("[Script Info]\n")
        (d / "manifest.json").write_text(json.dumps({"stub": True, "clock_anchor_epoch_ms": t0}))
        for extra in case.get("extra_files", []):  # a server log whose 422 line sits at t0 + 5 s
            (d / extra).write_text(json.dumps({"ts": "2026-12-17T06:45:05.000Z", "t_epoch_ms": t0 + 5000,
                                               "request_id": "req_stub0001", "status": 422, "error": "E_422"}) + "\n")
