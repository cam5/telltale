# M0 decision memo: build or adopt the core recorder

Status: ready for review. Phase 1 (source, licence, reader language) and Phase 2 (timestamp
precision, 10-minute drift, video timing, network check) are done. Task: TEL-2.
Machine for all numbers: MacBook Pro 13" M1 2020, 8 GB, macOS 26.5.2, Swift 6.3.3 (CLT).
No real recordings are used anywhere: synthetic input, tone or silence only.

## Recommendation

Build a thin Swift recorder (ScreenCaptureKit + CGEventTap + AVFoundation). Do not adopt
openadapt-capture as the core. Reasons, each from source:

- It stamps events inside a Python callback, not with the kernel's event time, so its
  precision is bounded by Python and the GIL. Measured: median 1.44 ms, p95 3.97 ms, max
  10.66 ms against 0.11 / 2.69 / 9.51 ms for the kernel stamp a Swift tap reads (table below).
- Its macOS observer drops events from other processes as "injected" (source pid above 0). Only
  with a patch in my test venv did it record my synthetic moves; real input is unaffected.
- Audio is a separate wall-clock-anchored stream with no drift correction, kept as FLAC in
  SQLite, so it cannot share a container clock with the video.
- No secure-input handling (the brief requires none logged), and a Python 3.11+ runtime plus
  FFmpeg are required at install.
- Its drag, click and AX-observation ideas are worth reading; we copy no code.

## openadapt-capture (source read, `OpenAdaptAI/OpenAdapt` `packages/capture`, 1.4.0)

- **Repo status:** standalone repo archived 2026-11-07; live copy is the monorepo
  [read: TEL-2 #27480]. MIT [read: `pyproject.toml`].
- **Event clock:** `utils.set_start_time` takes `time.time()` once; `get_timestamp()` adds a
  `perf_counter` offset (`utils.py:63-95`). The macOS observer (`input_observer/darwin.py:368`)
  uses it via `timestamp=self._clock()` inside the CGEventTap callback, so the stamp is
  callback time, not `CGEvent` time. `input.py:31` and `audio.py:205` still call `time.time()`
  directly (fallback and the `AudioRecorder` class). [read]
- **Video:** frames go through FFmpeg (`libx264`) with PTS computed from `get_timestamp()`
  differences (`video.py:1281-1291`). ScreenCaptureKit via PyObjC for window capture
  (`window_capture.py`); `mss` for desktop pixels (`desktop_capture.py:192`). Needs `ffmpeg` on PATH. [read]
- **Audio:** off by default. The recording path (`recorder.py:3090`) opens a 16 kHz mono
  `sounddevice` stream, transcribes on-device with faster-whisper, stores FLAC bytes in the DB
  (`recorder.py:3179`). No drift correction. Sentence segments only (fine now, see Decisions).
- **Drags:** raw down, moves, up are kept; `detect_drag_events` (`processing.py:627`) merges
  down, at least one move, up at least 10 px away into one `MouseDragEvent` with start,
  `dx`, `dy` and the raw events as `children`, so the full path survives. [read]
- **Secure input:** no reference in the package (grep for "secure" finds nothing). A password
  field would be logged. [read]
- **Accessibility:** `structural_observer/macos.py` uses `AXUIElementCopyElementAtPosition`;
  role, name, bounds, actions and window are stored with each action (`structural_observation`). [read]
- **macOS reliability:** the tap handler re-enables a tap disabled by timeout and marks the
  recording incomplete (`darwin.py:341-352`), a good idea to copy. Integrity manifest with SHA-256 per file.
- **Python 3.15 on this Mac cannot resolve the install; 3.14 works** (`[audio]` extra, 304 MB venv). [verified: pip]

## Licences (direct and transitive, `pip-licenses`, Python 3.14 venv with `[audio]`)

All MIT, BSD, Apache-2.0, ISC, PSF or MIT-CMU (Pillow) except the items below.
**Cameron decides these; I have not.**

- `tqdm` is `MPL-2.0 AND MIT`: weak, file-level copyleft. Fine as an unmodified dependency by most readings; not on our "MIT, BSD, Apache, ISC and similar" list.
- `soundfile` wheels bundle libsndfile (LGPL-2.1) and `av` wheels bundle FFmpeg libraries; I have not inspected the bundled licence files. [unverified]
- The Homebrew `ffmpeg` it calls is a separate process; its build licence (often GPL) was not checked. [unverified]
- Model weights downloaded by faster-whisper at first use are not in `pip-licenses`; they also need the network at process time, which breaks "no network at process time". [inferred: huggingface_hub dependency]

A thin Swift recorder pulls no third-party dependency for capture (system frameworks).

## Reframed and Screenize (source read, ideas only, no code copied)

- **Reframed** (MIT): `CursorMetadataRecorder` samples the cursor on an 8 ms timer (about 120 Hz)
  against `CMClockGetHostTimeClock`, with a pause offset; clicks via `NSEvent` global monitors;
  keystrokes as key code, modifier flags, down/up. Idea worth copying: host-clock offsets and an explicit pause offset.
- **Screenize** (Apache-2.0): every event carries both `processTimeMs` and `unixTimeMs`
  (`EventStream.swift`); clicks carry the AX element role, subrole, title, app and frame;
  keystrokes carry key code, character, repeat flag and modifiers. Idea worth copying: one
  event record with both clocks, AX element on the click record. It also records `velocity` per mouse sample.
- Neither stores secure-input state that I found. [read: grep]

## Audio in the bundle (Cameron's decisions in TEL-2 #27486)

Sentence timestamps are enough and there is no FLAC. The mic as an AAC track inside
`video.mp4` holds up for a Swift recorder: `AVAssetWriter` takes the screen and mic samples on
one host clock, and PCM for Whisper is kept only until transcription has run. It does not hold
up for openadapt-capture, which writes video through FFmpeg and audio into SQLite on a separate
clock; adopting it would need a post-hoc mux. [inferred: from source, not tried]

## Measurements

| Item | openadapt-capture | Thin Swift prototype |
|---|---|---|
| Event time error vs posted time, median / p95 / max ms (n=1000) | 1.439 / 3.969 / 10.655 (wall-clock stamp) | 0.111 / 2.694 / 9.509 (kernel event stamp); 0.810 / 4.393 / 11.228 (callback clock) |
| 10-minute mic drift, ms (frames / rate minus elapsed) | -260 (16 kHz, 599.99 s of samples in 600.25 s) | -107 (48 kHz, 600.10 s in 600.21 s); a 120 s run gave -134 |
| Video PTS vs host clock | not measured (it writes frames through FFmpeg, no PTS to compare) | 60 s SCStream: 1804 frames, PTS span 61.567 s vs mach span 61.552 s (14.6 ms apart); PTS minus receipt time -14 to +104 ms |
| Network connections during capture | none: 1,900 two-second `lsof -i` samples over all runs showed only `127.0.0.1` listening sockets from its worker processes | n/a (no network code) |

Harnesses: `spike/run.sh events|audio|video`, throwaway code. Method: `CGEventPost` mouse moves at
unique coordinates (50 to 200 ms apart), with mach time and wall time read just before each post;
the error is recorded time minus posted time, matched by coordinates. Machine: M1, 8 GB, macOS
26.5.2, run 2026-12-15 with Cameron away from the Mac; Chromium, Docket, Calendar and menu-bar
helpers were open, no other capture app. Permissions: Terminal already held all four.

Reading the numbers:

- Events: the Swift error is one-way latency from the post to the tap and is small; both are
  within 11 ms at worst. openadapt-capture's median is 1.3 ms later than the kernel stamp, which
  is fine for sentence-level sync. The injected-event filter above is the larger issue for
  tests, and a different one for real input.
- Mic drift: a 10-minute number is mostly a fixed start and stop offset (Swift: -134 ms at
  120 s, -107 ms at 600 s, so no growth); I cannot separate drift from that offset below about
  0.2 s. Neither shows drift beyond ~0.3 s in 10 minutes. openadapt-capture's extra 150 ms is one
  run and may be start-up latency. Its audio has no host-time stamps, so any gap would go
  unseen. Swift also reports buffer host time against sample count: 0.8 ms apart over 600 s.
- Video: the SCStream clock tracks the host clock within 15 ms per minute. Not run for
  openadapt-capture.
- Network: nothing left the machine during any capture. One-line caveat: two-second sampling can
  miss a very short connection.

Failed or odd runs, kept for honesty:

- The first events run was spoiled by Cameron's own input (145 of 1000 matched); rerun clean.
- Four of my harness bugs were fixed along the way (spawn guard, images flag, file race, enum
  compare). The openadapt run needs `capture_images=True`: it refuses to start with video and
  images both off.
- Two Swift mic runs ended early: 30.1 s of 600 s when run beside the openadapt mic test, and
  86 s of 600 s when run alone. A 120 s and a second 600 s solo run were complete. Cause not found;
  the recorder will need to detect a stopped engine and say so.
- AAC in `video.mp4` was not built or tested for either candidate; the answer above rests on source.

## Reader CLI language: Swift

No Rust toolchain on this Mac (`cargo`, `rustc` not found), so a Rust CLI adds a toolchain install for
every contributor and for CI. Measured with a small Swift program (`swiftc -O`, CLT only,
`spike/reader-bench/scan.swift`) on a synthetic 100,000-line, 18.5 MB JSONL:

- Scan with `JSONDecoder` per line, count by type and filter a 5 s window: 241 to 246 ms over 7 runs (user 0.24 s).
- Process start of a trivial 50 KB binary: median 2.3 ms, p95 2.9 ms, max 3.8 ms over 50 runs.

Rust was not measured because it is not installed; I make no claim about its speed. The data
size is small enough that parse time, not language, dominates, and one language for recorder and
reader keeps a single build. A binary index file can come later if 250 ms matters.
