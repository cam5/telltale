# usage: overlay-offsets.py ledger.jsonl direct.txt render.txt   (txt: "frame bright% red" per 30 fps frame)
# direct.txt: the video itself (no overlay): gives flash time minus ledger time.
# render.txt: the video as rendered by a player with overlay.ass: gives overlay frame minus flash frame.
import json, sys, statistics as st
FPS = 30.0
led = [json.loads(l) for l in open(sys.argv[1])]
clicks = [e for e in led if e["type"] in ("mouse.click", "mouse.doubleclick")]
def rows(p): return [tuple(map(int, l.split())) for l in open(p)]
def edges(r, col, on): return [x[0] for i, x in enumerate(r) if on(x[col]) and (i == 0 or not on(r[i - 1][col]))]
def near(xs, f): c = [x for x in xs if abs(x - f) <= 15]; return min(c, key=lambda x: abs(x - f)) if c else None
def stats(v): return f"n={len(v)} min {min(v):.0f} median {st.median(v):.0f} max {max(v):.0f}"

d = rows(sys.argv[2]); flash = edges(d, 1, lambda b: b > 50)
ms = []
for c in clicks:
    f = near(flash, round(c["t_video_ms"] / 1000 * FPS))
    if f is not None: ms.append(f / FPS * 1000 - c["t_video_ms"])
print(f"ledger clicks {len(clicks)}; visible click (flash) found for {len(ms)}")
if ms: print("flash frame time minus ledger t_video_ms, ms (30 fps grid, so +-33):", stats(ms))
r = rows(sys.argv[3]); flash = edges(r, 1, lambda b: b > 50); over = edges(r, 2, lambda n: n > 0)
offs = []
for o in over:
    v = near(flash, o)
    if v is not None: offs.append(o - v)
print(f"overlay rings seen {len(over)}, matched to a flash {len(offs)}")
if offs:
    print("overlay minus flash, frames:", stats(offs), f"; within one frame: {sum(abs(x) <= 1 for x in offs)}/{len(offs)}")
    print("per click:", offs)
