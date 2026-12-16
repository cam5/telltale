#!/usr/bin/env python3
# Checks that an optimised `telltale record` stops on SIGINT and on SIGTERM and writes its bundle. It builds the release
# binary and runs it with --no-screen --no-mic and no --duration: nothing is captured and no permission is needed.
# Build output: TELLTALE_BUILD or ~/Library/Caches/telltale/build.
# usage: python3 -I scripts/test-stop.py
import json, os, signal, subprocess, sys, tempfile, time

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
build = os.environ.get("TELLTALE_BUILD") or os.path.expanduser("~/Library/Caches/telltale/build")
subprocess.run(["swift", "build", "-c", "release", "--product", "telltale",
                "--package-path", here, "--scratch-path", build], check=True)
binary = os.path.join(build, "release", "telltale")
bundle = ["ledger.jsonl", "manifest.json", "overlay.ass"]


def check(sig, tmp):
    """Returns (passed, what happened)."""
    out, log = os.path.join(tmp, sig.name), os.path.join(tmp, sig.name + ".log")
    with open(log, "w") as err:
        p = subprocess.Popen([binary, "record", "--out", out, "--no-screen", "--no-mic"], stderr=err)
    try:
        until = time.monotonic() + 30
        while "recording to" not in open(log).read():
            if p.poll() is not None or time.monotonic() > until:
                return False, f"never said it was recording (exit {p.poll()}): {open(log).read().strip()}"
            time.sleep(0.05)
        sent = time.monotonic()
        p.send_signal(sig)
        try:
            rc = p.wait(timeout=5)
        except subprocess.TimeoutExpired:
            return False, "still running 5 s after the signal; killed"
        took = f"exit {rc} {1000 * (time.monotonic() - sent):.0f} ms after the signal"
        if rc != 0:
            return False, f"{took}: {open(log).read().strip()}"
        got = sorted(os.listdir(out))
        if got != bundle:
            return False, f"{took}, but the bundle holds {got}"
        listed = sorted(json.load(open(os.path.join(out, "manifest.json")))["files"])
        if listed != bundle:
            return False, f"{took}, but manifest.json lists {listed}"
        return True, f"{took}, wrote {', '.join(got)}"
    finally:
        if p.poll() is None:
            p.kill()
            p.wait()


failed = False
with tempfile.TemporaryDirectory() as tmp:
    for sig in (signal.SIGINT, signal.SIGTERM):
        ok, what = check(sig, tmp)
        failed |= not ok
        print(f"{'pass' if ok else 'FAIL'} {sig.name}: {what}", flush=True)
sys.exit(failed)
