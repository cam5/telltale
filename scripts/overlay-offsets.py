# M1 overlay check: per ledger mouse event, the frame where the white flash changes and where its overlay ring appears.
# usage: overlay-offsets.py regions LEDGER                          region list for overlaycheck, one line per mark
#        overlay-offsets.py tracks MANIFEST STREAMS.json PTS        video and audio track lengths, longest picture gap
#        overlay-offsets.py aligned direct.txt rendering.txt        lines the rendering up with the file by its flash, or fails
#        overlay-offsets.py flash LEDGER PTS direct.txt             flash time minus ledger time in the video itself
#        overlay-offsets.py table LEDGER PTS PLAYER raw.txt delayed.txt
# txt: overlaycheck output, "frame bright% count-per-region". PTS: the time of every frame in video.mp4, seconds.
import bisect, json, math, sys, statistics as st

FRAME_MS, WINDOW_S, BORD = 1000 / 30, 0.5, 5
WITHIN_MS = FRAME_MS + 1   # one 30 fps frame; frame times in a recording are not exact multiples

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

def times(path):
    return [float(line) for line in open(path)]

def onset(on, pts, at, rising=True):
    """The frame nearest time `at` (within WINDOW_S) where the boolean series turns on (or off)."""
    centre = bisect.bisect_left(pts, at)
    hits = [i for i in range(1, len(on)) if abs(pts[i] - at) <= WINDOW_S and on[i] == rising and on[i - 1] != rising]
    return min(hits, key=lambda i: abs(i - centre)) if hits else None

def measure(mark, r, index, pts):
    """(flash frame, ring frame) of one mark in one rendering; None where not found."""
    _, t, _, _, radius, _, ax, ay, goes_on = mark
    area = math.pi * ((radius + BORD) ** 2 - radius ** 2) * (0.5 if ax or ay else 1)
    flash = onset([row[1] > 50 for row in r], pts, t / 1000, goes_on)
    ring = onset([row[2 + index] >= 0.25 * area for row in r], pts, t / 1000)
    return flash, ring

def stats(v):
    return f"n={len(v)} min {min(v):.0f} median {st.median(v):.0f} max {max(v):.0f}"

def tracks(manifest, streams, pts):
    m = json.load(open(manifest))["video"]
    end = {}
    for s in json.load(open(streams))["streams"]:
        start, length = float(s["start_time"]), float(s["duration"])
        end[s["codec_type"]] = start + length
        print(f"{s['codec_type']} track: starts {start:.3f} s, lasts {length:.3f} s, ends {start + length:.3f} s")
    if "audio" in end:
        print(f"video end minus audio end: {(end['video'] - end['audio']) * 1000:+.0f} ms")
    length = end["video"] * 1000
    print(f"manifest video.duration_ms {m['duration_ms']}; video track {length:.0f} ms ({length - m['duration_ms']:+.0f} ms)")
    gaps = [b - a for a, b in zip(pts, pts[1:] + [end["video"]])]
    print(f"{len(pts)} frames; longest time one stays up {max(gaps) * 1000:.0f} ms")

def main(argv):
    mode = argv[1]
    if mode == "tracks":
        return tracks(argv[2], argv[3], times(argv[4]))
    if mode == "aligned":
        direct, r = rows(argv[2]), rows(argv[3])
        flash = lambda rs: [row[1] > 50 for row in rs]
        for k in range(3):   # VLC's output can be short a picture or two at the start, never later
            shifted = r[:1] * k + r[:len(r) - k]
            if flash(shifted) == flash(direct):
                if k:
                    open(argv[3], "w").write("".join(" ".join(map(str, row)) + "\n" for row in shifted))
                    print(f"{argv[3].rsplit('/', 1)[-1]}: starts {k} frame(s) late; shifted to match the file's flash frames")
                return
        sys.exit(f"{argv[3]}: the flash is not on the same frames as in the file, so frames cannot be matched")
    m = marks(argv[2])
    if mode == "regions":
        for _, _, x, y, radius, colour, ax, ay, _ in m:
            print(x, y, radius - 2, radius + BORD + (5 if radius == 36 else 2), colour, ax, ay)
    elif mode == "flash":
        pts, r, late = times(argv[3]), rows(argv[4]), []
        for mark in m:
            flash = onset([row[1] > 50 for row in r], pts, mark[1] / 1000, mark[8])
            if flash is not None: late.append(pts[flash] * 1000 - mark[1])
        print(f"video itself: flash found for {len(late)} of {len(m)} marks")
        if late: print("flash frame time minus ledger time, ms:", stats(late))
    else:
        pts, player, renders = times(argv[3]), argv[4], [("raw", rows(argv[5])), ("delayed", rows(argv[6]))]
        print(f"\n{player}: offset = ring frame time - flash frame time in the same rendering, ms; negative = ring early")
        print(f"{'mark':<12} {'ledger ms':>9} | " + " | ".join(f"{n + ': flash   ring    off':>28}" for n, _ in renders))
        offs = {n: [] for n, _ in renders}
        ms = lambda i: "-" if i is None else f"{pts[i] * 1000:.0f}"
        for i, mark in enumerate(m):
            cells = []
            for n, r in renders:
                flash, ring = measure(mark, r, i, pts)
                off = None if flash is None or ring is None else (pts[ring] - pts[flash]) * 1000
                if off is not None: offs[n].append(off)
                why = "no flash " if flash is None else "no ring " if ring is None else ""
                cells.append(f"{why}{ms(flash):>6} {ms(ring):>6} {'-' if off is None else f'{off:+.0f}':>5}".rjust(28))
            print(f"{mark[0]:<12} {mark[1]:>9} | " + " | ".join(cells))
        for n, _ in renders:
            v = offs[n]
            print(f"{player} {n}: within one frame {sum(abs(x) <= WITHIN_MS for x in v)}/{len(m)} marks" + (f"; offsets ms {stats(v)}" if v else ""))

main(sys.argv)
