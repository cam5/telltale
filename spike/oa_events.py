"""THROWAWAY (TEL-2). Record synthetic mouse moves with openadapt-capture; print one JSON row per move.
usage: python oa_events.py <capture_dir> <probe_binary> <count>   (capture_dir must not exist)"""
import json, subprocess, sys
from openadapt_capture import Recorder, CaptureSession
if __name__ == "__main__":
    d, probe, n = sys.argv[1], sys.argv[2], sys.argv[3]
    with Recorder(d, capture_video=False, capture_audio=False, capture_images=True,
                  capture_window_data=False, capture_structural_observations=False) as r:
        r.wait_for_ready()
        subprocess.run([probe, "post", d + "-post.jsonl", n], check=True)
    with CaptureSession.load(d) as c, open(d + "-oa.jsonl", "w") as f:
        for e in c.raw_events():
            if getattr(getattr(e, "type", ""), "value", "") == "mouse.move":
                f.write(json.dumps({"x": e.x, "y": e.y, "t": e.timestamp}) + "\n")
