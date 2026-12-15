# usage: overlay-offsets.py ledger.jsonl frames.txt...   (frames.txt: "frame bright% red" per 30 fps frame)
import json, sys, statistics as st
FPS = 30.0
led = [json.loads(l) for l in open(sys.argv[1])]
clicks = [e for e in led if e["type"] in ("mouse.click", "mouse.doubleclick")]
for path in sys.argv[2:]:
    rows = [tuple(map(int, l.split())) for l in open(path)]
    flash = [r[0] for i, r in enumerate(rows) if r[1] > 50 and (i == 0 or rows[i - 1][1] <= 50)]
    over = [r[0] for i, r in enumerate(rows) if r[2] > 0 and (i == 0 or rows[i - 1][2] == 0)]
    offs, ms = [], []
    for c in clicks:
        f_l = round(c["t_video_ms"] / 1000 * FPS)
        o = [x for x in over if abs(x - f_l) <= 15]; v = [x for x in flash if abs(x - f_l) <= 15]
        if not o or not v: print(f"  click at t_video_ms={c['t_video_ms']}: overlay frames {o} flash frames {v} (unmatched)"); continue
        o0, v0 = min(o, key=lambda x: abs(x - f_l)), min(v, key=lambda x: abs(x - f_l))
        offs.append(o0 - v0); ms.append(v0 / FPS * 1000 - c["t_video_ms"])
    print(f"{path}: frames={len(rows)} ledger clicks={len(clicks)} matched={len(offs)}")
    if offs:
        print(f"  overlay minus flash, frames: min {min(offs)} max {max(offs)} median {st.median(offs)}; within one frame: {sum(abs(x) <= 1 for x in offs)}/{len(offs)}")
        print(f"  flash frame time minus ledger t_video_ms (ms, 33 ms grid): min {min(ms):.0f} median {st.median(ms):.0f} max {max(ms):.0f}")
        print("  per click offsets:", offs)
