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
  (`CGEvent.timestamp`, nanoseconds on the mach clock, not mach ticks) minus the anchor's time on that clock. `t_epoch_ms` is anchor plus offset;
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
  `audio.buffers_not_accepted` counts mic buffers the AAC track did not take (writer not ready, no sample buffer,
  failed append). The watchdog did not run in the measurements below (see "Fixed after review").
- No network code exists in the recorder; the session script samples `lsof -i` on the recorder for the run.

## Fixed after review (TEL-2 #27878): measured with no capture

No screen or mic recording was made for this section. The numbers under "Measurements" are from the run before
these fixes. Run 5, below, was meant to replace them and did not.

**Pauses moved later audio earlier.** A synthesized tone fed to `AVAssetWriter` with the recorder's settings,
15 s of timestamps with no buffers from 5 s to 10 s, read back with `ffprobe` and `ffmpeg`:

| input | audio stream duration | second tone (recorded at 10 s) plays at |
|---|---|---|
| hole in the timestamps (before) | 10.000 s | 5.0 s |
| silence for the pause (after) | 15.000 s | 10.0 s |

No packet timestamp jumped in the "before" file: the samples are packed back to back. The recorder now writes
zeros while paused. A test covers it. Not covered: a buffer the writer does not take, or an engine restart,
still leaves a hole and moves later audio earlier; both show in the manifest. A late first buffer is kept
(a 1.5 s lead stayed 1.5 s).

**Late timers were timer leeway.** One mechanism per process, seconds late against schedule, AC power:

| mechanism | at 34.5 s | at 92.5 s | at 97.5 s | at 126 s |
|---|---|---|---|---|
| `asyncAfter` (the fixture used it) | 3.447 | 9.249 | 4.251 | 12.597 |
| `Task.sleep` (`--duration` used it) | | | | 12.552 |
| strict `DispatchSourceTimer`, zero leeway | 0.000 | 0.000 | 0.000 | 0.000 |

`asyncAfter` and `Task.sleep` with a `beginActivity(.userInitiatedAllowingIdleSystemSleep, .latencyCritical)`
assertion, the usual opt-out from App Nap, were as late as without it, so App Nap is not what delayed them.
The default leeway is about 10% of the delay, and the system batches wakeups inside it: the 92.5 s and 97.5 s
steps fired together at 101.75 s. That is the 0.84 s pause (posted event times of the last run put every step
10% late). The recorder and the fixture now use exact timers, and both log scheduled against fired time.
The 133.67 s video is this 126 s sleep firing late, less the 2.79 s before the first frame [inferred].

**The mic watchdog never ran.** It was a `Timer` scheduled from an async method, on a thread with no run loop: a
probe of that pattern fired 0 times in 5 s. It is now a dispatch timer on the main queue, with a test. "No early
stops" below still holds: it rests on `received_ms`, the last buffer time and the config-change notification.

**The event tap** no longer logs or undoes the disable that `stop()` itself causes. **Mouse marks** (click,
double-click, drag) are drawn 33 ms after their ledger time; the ledger is unchanged.

**Overlay tool.** It now looks for each mark's ring at that mark's own position, red or orange (drag start against
flash on, drag end against flash off), and prints one row per mark. The old tool looked for any red pixel turning
on, so a ring that appeared while another was still on screen had no edge. That, with steps bunched by the
late timers, is the likely reason 5 of 18 clicks had no offset [inferred: the video is deleted].

**VLC.** The headless transcode is replaced by playback through VLC's y4m video output (no window, software
decoding: with the hardware decoder VLC cannot blend the subtitles). On a synthetic clip with a flash one frame
after each of 13 marks, two runs gave identical per-frame output, raw and delayed, and VLC's offsets matched mpv's:

| synthetic clip, 13 marks | raw median (range) | delayed median (range) | within one frame |
|---|---|---|---|
| mpv | -1 (-1 to 0) | 0 (0 to 1) | 13/13 both |
| VLC | -1 (-1 to 0) | 0 (0 to 1) | 13/13 both |

This checks the tool and the players' subtitle timing, not the recorder. 33 ms becomes 3 or 4 centiseconds in
ASS, so about one mark in ten may not move a frame [inferred: rounding].

**Screen capture in the last run.** The fixture window closed when its script ended (120 s) and the recorder
ran until about 133 s, so the video's last seconds, like its first second or two, showed the real screen
[inferred: script timing]. That video is deleted. The fixture window now goes up before recording starts and
closes after the recorder exits.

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

**Run 5 (second recording, head `317b204`): failed, and recorded the real screen.** The fixture's window never
showed on the recorded display, where another app was full screen. The synthetic input went to that app, and the video
held 126 s of the real screen with room audio. Every one of its 3534 frames was bright (luma mean 212 to 217), from
before the first click. The overlay check was stopped, and the video and every rendered frame deleted; no frame was
viewed. The likely cause is that the window did not ask to appear over a full-screen app [inferred].

Changed since, and **not yet run against a real window**:

- `synth` uses the accessory activation policy and `canJoinAllSpaces` + `fullScreenAuxiliary`.
- Before `up` (so before the recorder starts), before every press, move, key and scroll, and five times a second, it
  requires its window to be on the visible Space and topmost at the target point, and itself to be active. Otherwise
  it releases a held button and exits, and the session script stops the recorder. Active alone is not enough: the
  ledger of run 5 shows `synth` active at the start. A test covers the decision, not the AppKit calls.
- `m1-session.sh` stops on a failed build, and leaves no video or rendered frame however it ends
  (`scripts/test-session.sh`, stand-ins, no capture: 6 of 6 cases pass).

Recorder numbers from run 5, which do not depend on what was on screen:

| | value |
|---|---|
| requested / manifest video duration | 126 s / 126.181 s |
| `ffprobe` | H.264 1920x1080 126.182 s; AAC 126.059 s, starting at 0.166 s |
| frames, dropped | 3534, 0 |
| duration stop, scheduled / fired | 126.000 s / 126.000 s |
| fixture steps, latest | 0.001 s late |
| audio | `ended_early` false, `incidents` empty, `buffers_not_accepted` 0 |
| `event_tap_incidents` | empty |
| socket lines for the recorder (`lsof -i` every 2 s) | 0 |

The overlay offsets for this session were not measured.

## Overlay check method and limits

`scripts/m1-session.sh` puts up the `synth` fixture (a black window over the whole main display that turns white
while the mouse button is down), records a fixed 2-minute script of synthetic input, then prints `ffprobe` of the
video, the manifest numbers and `scripts/overlay-check.sh`, and deletes the video. The check resamples to 30 fps and
renders `overlay.ass`, raw and delayed, in mpv (`--vo=image`, libass) and in VLC (y4m output). Offsets are ring
frame minus flash frame within one rendering, in 30 fps frames. One session is a sample, not a distribution.
The overlay table under "Measurements" used the earlier tool (red rings only, VLC transcode).
