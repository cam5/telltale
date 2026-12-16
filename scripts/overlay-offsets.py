# M1 overlay check: per ledger mouse event, the frame where the white flash changes and where its overlay ring appears.
# usage: overlay-offsets.py regions LEDGER                      region list for overlaycheck, one line per mark
#        overlay-offsets.py table LEDGER PLAYER raw.txt delayed.txt
#        overlay-offsets.py flash LEDGER direct.txt            flash time minus ledger time in the video itself
# txt: overlaycheck output, "frame bright% count-per-region". Frames are 30 fps.
import json, math, sys, statistics as st

FPS, WINDOW, BORD = 30.0, 15, 5

def marks(ledger):
    """One mark per ring the overlay draws: (label, ledger ms, x, y, radius, colour, away_x, away_y, flash goes on)."""
    out = []
    for line in open(ledger):
        e = json.loads(line)
        t, p = e["t_video_ms"], e.get("pos")
        if e["type"] == "mouse.click": out.append(("click", t, p["x"], p["y"], 24, "red", 0, 0, True))
        elif e["type"] == "mouse.doubleclick": out.append(("doubleclick", t, p["x"], p["y"], 36, "red", 0, 0, True))
        elif e["type"] == "mouse.drag":
            q = e["pos_end"]
            ax, ay = p["x"] - q["x"], p["y"] - q["y"]   # the half of each ring that points away from the drag line
            out.append(("drag start", t, p["x"], p["y"], 12, "orange", ax, ay, True))
            out.append(("drag end", t + e["duration_ms"], q["x"], q["y"], 12, "orange", -ax, -ay, False))
    return out

def rows(path):
    return [[int(v) for v in line.split()] for line in open(path)]

def onset(on, centre, rising=True):
    """The frame nearest `centre` (within WINDOW) where the boolean series turns on (or off)."""
    hits = [i for i in range(max(1, centre - WINDOW), min(len(on), centre + WINDOW + 1)) if on[i] == rising and on[i - 1] != rising]
    return min(hits, key=lambda i: abs(i - centre)) if hits else None

def measure(mark, r, index):
    """(flash frame, ring frame) of one mark in one rendering; None where not found."""
    _, t, _, _, radius, _, ax, ay, goes_on = mark
    centre = round(t / 1000 * FPS)
    area = math.pi * ((radius + BORD) ** 2 - radius ** 2) * (0.5 if ax or ay else 1)
    flash = onset([row[1] > 50 for row in r], centre, goes_on)
    ring = onset([row[2 + index] >= 0.25 * area for row in r], centre)
    return flash, ring

def stats(v):
    return f"n={len(v)} min {min(v):.0f} median {st.median(v):.0f} max {max(v):.0f}"

def show(v):
    return "-" if v is None else str(v)

def main(argv):
    mode, m = argv[1], marks(argv[2])
    if mode == "regions":
        for _, _, x, y, radius, colour, ax, ay, _ in m:
            print(x, y, radius - 2, radius + BORD + (5 if radius == 36 else 2), colour, ax, ay)
    elif mode == "flash":
        r, late = rows(argv[3]), []
        for mark in m:
            flash = onset([row[1] > 50 for row in r], round(mark[1] / 1000 * FPS), mark[8])
            if flash is not None: late.append(flash / FPS * 1000 - mark[1])
        print(f"video itself: flash found for {len(late)} of {len(m)} marks")
        if late: print("flash frame time minus ledger time, ms (30 fps grid, so +-33):", stats(late))
    else:
        player, renders = argv[3], [("raw", rows(argv[4])), ("delayed", rows(argv[5]))]
        print(f"\n{player}: offset = ring frame - flash frame in the same rendering; negative = ring early")
        print(f"{'mark':<12} {'ledger ms':>9} | " + " | ".join(f"{n + ': flash  ring  off':>24}" for n, _ in renders))
        offs = {n: [] for n, _ in renders}
        for i, mark in enumerate(m):
            cells = []
            for n, r in renders:
                flash, ring = measure(mark, r, i)
                off = None if flash is None or ring is None else ring - flash
                if off is not None: offs[n].append(off)
                why = "no flash " if flash is None else "no ring " if ring is None else ""
                cells.append(f"{why}{show(flash):>6} {show(ring):>5} {show(off):>4}".rjust(24))
            print(f"{mark[0]:<12} {mark[1]:>9} | " + " | ".join(cells))
        for n, _ in renders:
            v = offs[n]
            print(f"{player} {n}: measured {len(v)} of {len(m)}" + (f"; frames {stats(v)}; within one frame {sum(abs(x) <= 1 for x in v)}/{len(v)}" if v else ""))

main(sys.argv)
