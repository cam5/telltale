# telltale

A free, open-source macOS tool that records a session of someone using a product and
produces a bundle an AI agent can read: screen video, a time-aligned ledger of input
events, and a time-synced transcript of spoken narration. Every event carries a wall-clock
timestamp, so the ledger can be joined against application and server logs afterwards.

Status: milestone 1 (core capture), in review. Build with SwiftPM (Command Line Tools are enough):

```
swift build -c release --scratch-path ~/Library/Caches/telltale/build
scripts/test.sh                                  # unit tests (swift-testing via the CLT framework path)
python3 -I scripts/test-stop.py                  # release build stops on SIGINT and SIGTERM; captures nothing
telltale record --out DIR [--duration S] [--redact-text] [--input UID-OR-NAME | --no-mic] [--no-screen]
telltale devices                                 # audio inputs: UID and name, * marks the system default
telltale overlay DIR [--mouse-delay-ms N] [--out FILE]   # regenerate overlay.ass from ledger.jsonl
telltale transcribe DIR --wav FILE [--settings FILE]      # merge a command-line transcriber's sentences into the bundle
```

`record` needs Screen Recording, Input Monitoring and Microphone for the app you run it from.
It starts when the command starts, ends on Ctrl-C, SIGTERM or `--duration`, and pauses or resumes with
Control-Option-Command-P. It writes `video.mp4`, `ledger.jsonl`, `overlay.ass` and `manifest.json`.
With both `--no-screen` and `--no-mic` it captures nothing and writes no `video.mp4`.

The mic is the system default input unless `--input` names another: an exact UID from `telltale devices`, else an exact
name. A name two devices share is refused and their UIDs listed. `manifest.json` records the input under `audio.input`
(`uid`, `name`, `selection`: `chosen` or `default`; a default is the one at the start). If a chosen input disconnects,
the audio ends there with a `device_lost` incident and screen and events go on; no other mic takes over.

With Accessibility granted too, each click and drag carries a `target` read from the element under the pointer at the
press: `{"role","title","app","window"}`. A field's content is never read. Static
text is: it is its own title, unless `--redact-text`. `target` is null when the app does not answer within 0.5 s.

`transcribe` runs the command in `~/Library/Application Support/Telltale/settings.json`
(`{"transcriber": {"command": "...", "args": [...]}}`; `{wav}` is the 16 kHz mono WAV, `{out}` a file prefix the tool
writes `.json`, `.vtt` or `.srt` to, and with no `{out}` the result is read from stdout). It reads whisper.cpp JSON,
Telltale JSON (`start`, `end`, `text`, optional `words`, in seconds), SRT and VTT. Segments become one `speech.segment`
per sentence in `ledger.jsonl` (`text`, `t_video_ms` = start, `duration_ms`) and `transcript.json`, and each sentence's
edges are snapped inward to where the WAV is voiced. `scripts/transcribe-check.sh` measures this against `say` speech
with known timings; whisper.cpp needs `--vad -vm <silero model>` for usable timings (see the TEL-21 report).

`scripts/target-session.sh` checks targets on Calculator with synthetic input. `axprobe` (built with the package) times
the reads against an unseen window of its own.

- [docs/install.md](docs/install.md): install the downloaded app
- [docs/release.md](docs/release.md): make that download
- [docs/brief.md](docs/brief.md): goal, bundle format, architecture, milestones, constraints
- [docs/decisions.md](docs/decisions.md): what was decided, why, and what was rejected

Main repository: GitLab (cam5/telltale). The GitHub repository is a mirror; open issues and
merge requests on GitLab.

Licence: Apache-2.0.

`transcribe` can also run Parakeet TDT 0.6B v3 from a model folder already on disk, through FluidAudio:
`telltale transcribe DIR --wav FILE --parakeet [FOLDER]`, or `{"transcriber": {"model": "parakeet", "path": FOLDER}}` in settings
(`path` is optional). The default folder is `~/Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3`. It
never downloads: a missing or incomplete folder is an error that names the folder. Weights licence: see `NOTICES.md`.
