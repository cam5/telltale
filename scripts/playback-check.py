#!/usr/bin/env python3
# When do overlay marks appear and clear in real-time playback of a video that has few frames? No capture, no window.
# Makes two 18 s synthetic clips from the same screen, never resampled: "sparse" has a frame only when the screen changes
# (what ScreenCaptureKit delivers), "repeated" has one every 1/30 s (what the recorder writes). Each frame carries its
# number as black and white blocks. Plays each with its overlay.ass in mpv and VLC through outputs that write every
# picture they show (mpv vo=kitty to a pipe, VLC y4m), and reports for each mark:
#   frame: the time of the first video frame shown with the mark, and of the first one after it without (exact)
#   clock: when that picture arrived, from a monotonic clock zeroed on the white frame (noisy: tens of ms, mpv draws ahead)
# usage: playback-check.py [WORK_DIR]      needs a release build (TELLTALE_BUILD) for `telltale overlay`
import base64, json, os, re, signal, subprocess, sys, time

VLC = os.environ.get("VLC", "/Applications/VLC.app/Contents/MacOS/VLC")

W, H, FPS, LENGTH, FLASH = 640, 360, 30, 18, 11.0
SCREEN_CHANGES = [0, 96, 150, 330, 332, 450, 539]   # frame numbers; 330 and 331 are white
MARKS = [("ring", 160, 90, 3030, 3430), ("text", 6000, 8000), ("ring", 480, 90, 11030, 11430)]   # as written in the ASS

def make_clips(work):
    os.makedirs(work, exist_ok=True)
    events = [{"t_video_ms": 3000, "type": "mouse.click", "pos": {"x": 160, "y": 90}},
              {"t_video_ms": 6000, "type": "key.type", "pos": None, "duration_ms": 500, "text": "hello telltale"},
              {"t_video_ms": 11000, "type": "mouse.click", "pos": {"x": 480, "y": 90}}]
    with open(work + "/ledger.jsonl", "w") as f:
        for e in events: f.write(json.dumps({"t_epoch_ms": 0, "target": None, "text": None, "source": "os", **e}) + "\n")
    with open(work + "/manifest.json", "w") as f: json.dump({"video": {"width": W, "height": H}}, f)
    build = os.environ.get("TELLTALE_BUILD", os.path.expanduser("~/Library/Caches/telltale/build"))
    subprocess.check_call([build + "/release/telltale", "overlay", work])
    # white for frames 330-331, then the frame number in ten blocks along the bottom left
    draw = ["drawbox=c=white:t=fill:enable='between(n,330,331)'", "drawbox=x=0:y=350:w=100:h=10:c=black:t=fill"]
    draw += [f"drawbox=x={k * 10}:y=350:w=10:h=10:c=white:t=fill:enable='gt(bitand(n,{1 << k}),0)'" for k in range(10)]
    keep = "select='" + "+".join(f"eq(n,{n})" for n in SCREEN_CHANGES) + "'"
    for name, filters in (("sparse", draw + [keep]), ("repeated", draw)):
        subprocess.check_call(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", f"color=black:s={W}x{H}:r={FPS}:d={LENGTH}",
                               "-vf", ",".join(filters), "-fps_mode", "passthrough", "-c:v", "libx264", "-bf", "0",
                               "-pix_fmt", "yuv420p", f"{work}/{name}.mp4"])

def frame_ms(rgb, w):
    n = sum(1 << k for k in range(10) if rgb[(355 * w + k * 10 + 5) * 3] > 128)
    return round(n * 1000 / FPS)

def see(rgb, w, h, mark):
    def px(x, y):
        i = (y * w + x) * 3
        return rgb[i], rgb[i + 1], rgb[i + 2]
    if mark[0] == "ring":
        cx, cy = mark[1], mark[2]
        return sum(1 for y in range(cy - 30, cy + 31) for x in range(cx - 30, cx + 31)
                   if (lambda r, g, b: r > 170 and g < 90 and b < 100)(*px(x, y))) > 100
    # white text on its dark box; an all-white video picture is not text
    return not white(rgb, w, h) and sum(1 for y in range(h - 110, h - 40, 2) for x in range(w // 4, 3 * w // 4, 2) if min(px(x, y)) > 180) > 40

def white(rgb, w, h):
    return all(min(rgb[(y * w + x) * 3:(y * w + x) * 3 + 3]) > 200 for y in range(20, h // 2, 40) for x in range(20, w, 40))

def mpv(video, ass, work, w, h, length):
    # vo=kitty writes each picture it shows to stdout as base64 RGB, when it shows it. (vo=image is not paced.)
    p = subprocess.Popen(["mpv", "--no-config", "--really-quiet", "--no-audio", "--sub-file=" + ass, "--vo=kitty",
                          "--vo-kitty-use-shm=no", f"--vo-kitty-width={w}", f"--vo-kitty-height={h}", "--vo-kitty-cols=80",
                          "--vo-kitty-rows=24", "--vo-kitty-alt-screen=no", "--vo-kitty-config-clear=no", video],
                         stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
    shots, pending, data = [], b"", []
    while True:
        chunk = p.stdout.read1(1 << 20)
        if not chunk: break
        now = time.monotonic()
        pending += chunk
        while True:
            a = pending.find(b"\x1b_G"); z = pending.find(b"\x1b\\", a + 3)
            if a < 0 or z < 0: break
            head, _, body = pending[a + 3:z].partition(b";")
            pending = pending[z + 2:]
            if b"f=24" in head: data = [body]
            elif data: data.append(body)
            if data and b"m=0" in head:
                shots.append((now, b"".join(data))); data = []
    p.wait()
    for t, b64 in shots:
        # mpv's terminal thread can write a mode escape into the middle of a picture (seen at exit)
        yield t, base64.b64decode(re.sub(rb"\x1b\[[?0-9;]*[A-Za-z]", b"", b64))

def vlc(video, ass, work, w, h, length):
    fifo, raw = work + "/vlc.y4m", work + "/vlc.rgb"
    if os.path.exists(fifo): os.remove(fifo)
    os.mkfifo(fifo)
    p = subprocess.Popen([VLC, "-I", "dummy", "--no-audio", "--codec=avcodec", "--avcodec-hw=none", "--no-drop-late-frames",
                          "--no-skip-frames", "--no-video-title-show", "--no-osd", "--sub-file=" + ass, "--vout=yuv",
                          "--yuv-file=" + fifo, "--yuv-yuv4mpeg2", "--play-and-exit", video],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    def late(*_): p.kill()
    signal.signal(signal.SIGALRM, late); signal.alarm(int(length) + 10)
    times = []
    with open(fifo, "rb") as f, open(raw + ".yuv", "wb") as out:
        f.readline()
        while True:
            if not f.readline().startswith(b"FRAME"): break
            buf = f.read(w * h * 3 // 2)
            if len(buf) < w * h * 3 // 2: break
            times.append(time.monotonic()); out.write(buf)
    signal.alarm(0); p.wait(); os.remove(fifo)
    subprocess.check_call(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "yuv420p", "-s", f"{w}x{h}",
                           "-i", raw + ".yuv", "-f", "rawvideo", "-pix_fmt", "rgb24", raw])
    with open(raw, "rb") as f:
        for t in times:
            yield t, f.read(w * h * 3)
    os.remove(raw); os.remove(raw + ".yuv")

def main(argv):
    work = argv[1] if len(argv) > 1 else os.path.expanduser("~/Library/Caches/telltale/playback-check")
    make_clips(work)
    for clip in ("sparse", "repeated"):
        video = f"{work}/{clip}.mp4"
        for name, play in (("mpv", mpv), ("VLC", vlc)):
            shots = [(t, white(rgb, W, H), frame_ms(rgb, W), [see(rgb, W, H, m) for m in MARKS])
                     for t, rgb in play(video, work + "/overlay.ass", work, W, H, LENGTH)]
            t0 = next(t for t, is_white, _, _ in shots if is_white) - FLASH
            print(f"\n{clip} clip, {name}: {len(shots)} pictures")
            print(f"{'mark':<5} {'on ms':>6} {'frame':>6} {'late':>6} {'clock':>6} | {'off ms':>6} {'frame':>6} {'late':>6} {'clock':>6}")
            for i, m in enumerate(MARKS):
                a, b = m[-2], m[-1]
                on = next((x for x, s in enumerate(shots) if s[3][i]), None)
                off = None if on is None else next((s for s in shots[on:] if not s[3][i]), None)
                def cell(shot, want):
                    if shot is None: return f"{want:>6} {'never':>6} {'-':>6} {'-':>6}"
                    return f"{want:>6} {shot[2]:>6} {shot[2] - want:>+6} {round((shot[0] - t0) * 1000):>6}"
                print(f"{m[0]:<5} {cell(None if on is None else shots[on], a)} | {cell(off, b)}")

main(sys.argv)
