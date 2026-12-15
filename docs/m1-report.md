# M1 report: core capture produces a valid bundle

Status: code and unit tests done; the recorded measurements below are PENDING until Cameron says
"ready" on TEL-2 (a test recording needs his go-ahead). Task: TEL-2. Machine: MacBook Pro 13" M1
2020, 8 GB, macOS 26.5.2, Swift 6.3.3 (CLT). Synthetic input and silence or ambient mic only; no
recording is in the repo.

## What M1 is

`telltale record` writes `video.mp4` (H.264 screen plus the mic as an AAC track, one AVAssetWriter,
one host clock), `ledger.jsonl`, `overlay.ass` and `manifest.json`. `telltale overlay DIR` rebuilds
`overlay.ass` from the ledger.

- Timing: the wall clock is read once (`Anchor`). Every event time is its kernel event stamp
  (`CGEvent.timestamp`, mach time) minus the anchor's mach time. `t_epoch_ms` is anchor plus offset;
  `t_video_ms` is the offset minus the first video frame's offset (`manifest.video.start_offset_ms`).
  Video and mic samples carry host-clock presentation times, so they share the container clock.
- Ledger fields: the brief's minimum (`t_epoch_ms`, `t_video_ms`, `type`, `pos`, `target` always null,
  `text`, `source` "os"), plus on some types `pos_end`, `duration_ms`, `scroll_dx`, `scroll_dy`. These
  four extras are new in M1; any change after M1 is Cameron's call.
- Types: `mouse.click`, `mouse.doubleclick` (replaces the click pair, at the first click's time),
  `mouse.drag` (down, moves, up; endpoints only, 10 px threshold), `mouse.scroll` (bursts within
  300 ms), `key.type` (runs, broken by a 2 s gap, a click, a shortcut or a special key; delete edits the
  run), `key.shortcut` (command or control chords, return, tab, escape, arrows, function keys), `app.focus`.
- Privacy: recording runs only between the command's start and Ctrl-C or `--duration`. Control-Option-Command-P
  pauses and resumes (events, frames and audio are dropped; the pauses are listed in the manifest). While
  macOS secure input is on, key events are dropped before anything is stored, and only a count goes in the
  manifest. `--redact-text` stores typed text as `[redacted]`. `--no-screen` records audio only and captures no input.
- Stopped-engine check: the recorder listens for `AVAudioEngineConfigurationChange`, restarts the engine
  if the input format is unchanged, and ends audio (and says so) if it changed; a one-second watchdog
  flags an engine that is not running or no buffer for 2 s. Every incident goes in `manifest.audio.incidents`
  with its offset, and `audio.ended_early` is true if audio stops more than 2 s before the end.
- No network code exists in the recorder; the session script samples `lsof -i` on the recorder for the run.

## Measurements

PENDING: 2-minute synthetic session (`scripts/m1-session.sh`), overlay offset in VLC, 10-minute mic
run (`scripts/mic-run.sh`).

## Overlay check method and limits

`scripts/m1-session.sh` runs the `synth` fixture (a black window over the whole main display that turns
white while the mouse button is down, with a fixed 2-minute script of synthetic input) under the recorder.
`scripts/overlay-check.sh` resamples the video to 30 fps, has VLC render `overlay.ass` over it (headless
transcode with subtitle overlay), and finds for each overlay ring the frame where the white flash starts.
Offsets are in 30 fps frames.

- mpv is not installed on this Mac and this ffmpeg has no libass, so only VLC is measured. Installing mpv
  is a system-wide install, which I did not do without asking.
- VLC's transcode path adds its own subtitle timing noise. On a generated clip with known offsets the tool
  returned 0, 3 and 2 frames for expected 0, 3 and 0: up to two frames of the renderer's own jitter.
