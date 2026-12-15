# M1 report: core capture produces a valid bundle

Status: measured on 2026-12-15 with Cameron's go-ahead (TEL-2 #27866). Task: TEL-2. Machine: MacBook Pro 13" M1
2020 (MacBookPro17,1), 8 GB, macOS 26.5.2, Swift 6.3.3 (CLT). Apps open during the runs: Chromium, Terminal,
Docket, Finder, iA Writer, Calendar, System Settings, Slack, Signal, Messages (not closed; Cameron's own
session). AirPods out. Synthetic input and ambient mic only; no recording is in the repo.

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

**Early mic stops: none recurred.** Two 10-minute mic-only runs (`scripts/mic-run.sh 600 a|b`, run one after the
other), both complete, `ended_early` false, `incidents` empty:

| run | received_ms | last_buffer_offset_ms | recorded_span_ms | frames at 48 kHz |
|---|---|---|---|---|
| a | 600300 | 600450 | 600194 | 28814400 |
| b | 600400 | 600526 | 600297 | 28819200 |

The 2-minute session's audio also ended normally (received 133400 ms, span 133299 ms, no incidents). In M0 two of
four Swift runs stopped at 30 s and 86 s with no cause found; Cameron suspected AirPods changing the input list.
With AirPods out, 0 of 3 runs here stopped early. That fits his theory but does not prove it: M0's cause was
never observed, and the config-change check has not fired yet.

**2-minute synthetic session** (`scripts/m1-session.sh`, final run): `video.mp4` 133.67 s, 247 frames (ScreenCaptureKit
sends frames on change, so a still screen gives few), 1920x1080, 0 frames dropped (`dropped_writer_not_ready`),
first frame 2.79 s after the anchor. Ledger: 27 events (16 click, 2 double-click, 2 drag, 2 scroll, 1 `key.type`
"hello telltale", 1 `key.shortcut`, 3 `app.focus`). 0 socket lines for the recorder from `lsof -i` sampled every
2 s over the run (a connection shorter than 2 s could be missed).

- Privacy: the click and the typed "unseen" sent while paused are not in the ledger. The six keys of "secret"
  typed under secure input are not in the ledger either, but `secure_input_keys_dropped` is 0: macOS delivered
  them to no tap, so the recorder never saw them [inferred]. The counter only counts keys that reach the tap.
- Event time vs the visible flash (30 fps grid, so +-33 ms): median +50 ms, range -88 to +98 ms, 17 of 18 clicks
  found. The flash shows about a frame and a half after the kernel stamp, which is display latency.
- `event_tap_incidents` lists "tap disabled (user input)" at about 136 s, after the end of the session script; the
  recorder re-enables the tap. Not seen mid-session.

**Overlay offset** (overlay ring frame minus visible flash frame, 30 fps frames; negative = overlay early; 13 of
the 17 flashes had a matching ring; the rest had none within 15 frames):

| player | n | min | median | max | within one frame |
|---|---|---|---|---|---|
| mpv 0.42.0 (`--vo=image`, libass) | 13 | -2 | -1 | -1 | 11/13 |
| VLC, first render (headless transcode, soverlay) | 13 | -2 | -1 | 7 | 5/13 |
| VLC, second render of the same video | 13 | -2 | -1 | 5 | 7/13 |

Per click, mpv: -2 -1 -1 -1 -1 -1 -2 -1 -1 -1 -1 -1 -1. VLC first: -1 -2 3 -1 -1 2 -1 -2 -2 -2 -2 7 -1;
second: -1 -1 5 2 4 -1 -1 -1 -1 5 2 -2 -1. The same video gives different VLC offsets on each render; mpv gave the same twice.
Both medians are -1 frame, matching the display latency above. mpv meets the one-frame target for 11 of 13
clicks (the other two are 2 frames early). VLC's spread is wider; its transcode path adds up to two frames of
its own jitter (see limits), so I do not claim a VLC miss from this. mpv was installed by Cameron during the run
(TEL-2 #27872), not by me.

## Failed and fixed runs

Four earlier session runs this day were not usable; the fixes are in this MR.

- Run 1: every click time was 41.7 times too large. The recorder converted the CGEvent stamp from mach ticks to
  ns, but on this Mac that stamp is already ns. Fixed in `Recorder.swift`. The M0 unit tests did not cover
  this (the clock lives in the executable). The first 19 s of that run's video also showed the real screen,
  because the fixture window was not up yet; it was deleted unwatched.
- Run 2: modifiers from the previous run's pause chord stayed set, so typing logged as `key.shortcut` and clicks
  did not flash. The fixture now clears flags on typing and on key-up.
- Runs 3 and 4: flashes showed for 3 of 18 clicks. The fixture slept on the main thread between mouse-down and
  mouse-up, so the window never drew the flash. The script now runs on a background queue, and a global
  monitor flips the flash when the window is not active. 17 of 18 flashes in the final run.
- The overlay script died after VLC (wrong build directory, then a failing `kill` under `set -e`); both fixed, and it now also renders in mpv when installed.
- Still odd: in the final run the fixture script ran about 9 s late after the secure-input step, so the pause and
  resume chords were 0.84 s apart instead of 5 s. The privacy checks above still held. Cause not found.

## Overlay check method and limits

`scripts/m1-session.sh` runs the `synth` fixture (a black window over the whole main display that turns
white while the mouse button is down, with a fixed 2-minute script of synthetic input) under the recorder.
`scripts/overlay-check.sh` resamples the video to 30 fps, has VLC render `overlay.ass` over it (headless
transcode with subtitle overlay), and finds for each overlay ring the frame where the white flash starts.
Offsets are in 30 fps frames.

- mpv renders `overlay.ass` through `mpv --vo=image` (JPEG frames, then the same detector). This ffmpeg has no libass.
  One session, one run per player: the numbers are a sample, not a distribution.
- VLC's transcode path adds its own subtitle timing noise. On a generated clip with known offsets the tool
  returned 0, 3 and 2 frames for expected 0, 3 and 0: up to two frames of the renderer's own jitter.
