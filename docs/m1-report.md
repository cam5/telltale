# M1 report: core capture produces a valid bundle

Status: measured on 2026-12-15, the third recording (TEL-2 #28173, #28177), at commit `1c10df4`. Task: TEL-2. Machine: MacBook Pro 13" M1
2020 (MacBookPro17,1), 8 GB, macOS 26.5.2 (25F84), Swift 6.3.3 (CLT), AC power, screen unlocked and held awake
(`caffeinate -di`; Amphetamine was also running). Two external 1920x1080 displays; the recorder records the main one.
Mic: the default input, a Logitech C930e webcam. AirPods absent. Apps open: Chromium, Terminal, Docket, Finder (front),
iA Writer, Calendar, System Settings. Slack, Signal and Messages not running. Nobody touched an input device for the
five minutes before the run (292 s idle). Synthetic input and room sound only; no recording is in the repo, and the video is deleted.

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

No screen or mic recording was made for this section. The final recording, under "Measurements", was made after these fixes.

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
steps fired together at 101.75 s. That is the 0.84 s pause (posted event times of the first recording put every step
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

**Screen capture in the first recording.** The fixture window closed when its script ended (120 s) and the recorder
ran until about 133 s, so the video's last seconds, like its first second or two, showed the real screen
[inferred: script timing]. That video is deleted. The fixture window now goes up before recording starts and
closes after the recorder exits.

## Measurements

### 2-minute synthetic session (final recording, `scripts/m1-session.sh`)

| | value |
|---|---|
| requested duration / manifest `video.duration_ms` | 126 s / 126.145 s |
| duration stop, scheduled / fired | 126.000 s / 126.000 s |
| `ffprobe` container duration | 126.085 s |
| `ffprobe` video stream | H.264 1920x1080, starts 0.000 s, 117.867 s, 211 frames |
| `ffprobe` audio stream | AAC, starts 0.133 s, 125.952 s |
| frames dropped (`dropped_writer_not_ready`) | 0 |
| `manifest.audio` | `ended_early` false, `incidents` empty, `buffers_not_accepted` 0, received 125.900 s |
| `event_tap_incidents` | empty |
| fixture steps | 30, latest 0.001 s late |
| pause | 6.000 s (the script sends the chords 6 s apart) |
| socket lines for the recorder (`lsof -i` every 2 s) | 0 |

**The video track is 8.2 s shorter than the audio.** ScreenCaptureKit sends a frame only when the screen changes, and
the recorder writes no closing frame, so the track ends at the last change (last frame at 114.4 s). The container still
lasts 126.085 s. A tool that asks for a frame after the video track ends may get none [unverified]. Changed in TEL-5 (below).

**Ledger:** 25 events (16 click, 2 double-click, 2 drag, 2 scroll, 1 `key.type` "hello telltale", 1 `key.shortcut`,
1 `app.focus` naming `synth`). The fixture's window received all 23 mouse presses it posted, and no other app took
focus. Nothing typed while paused or under secure input is in the ledger. `secure_input_keys_dropped` is 0: macOS
delivered those keys to no tap, so the recorder never saw them [inferred].

**Event time against the visible flash** (flash frame time minus ledger time; 30 fps grid, so +-33 ms): 22 of 22 marks,
median 54 ms, range 21 to 87 ms. This is display latency.

### Overlay offset

Overlay ring frame minus visible flash frame, in 30 fps frames; negative means the overlay is early. "Raw" draws the
mark at its ledger time; "delayed" draws it 33 ms later, which is what the recorder writes.

| player, overlay | marks measured | min | median | max | within one frame |
|---|---|---|---|---|---|
| mpv 0.42.0, raw | 22/22 | -2 | -1 | 0 | 21/22 |
| mpv 0.42.0, delayed | 22/22 | -1 | 0 | 1 | **22/22** |
| VLC, raw | 22/22 | -2 | -1 | 0 | 21/22 |
| VLC, delayed | 22/22 | -1 | 0 | 1 | **22/22** |

Two VLC renders of the delayed overlay gave identical output. Every ledger click and drag end, and both drag starts:

| mark | ledger ms | mpv raw | mpv delayed | VLC raw | VLC delayed |
|---|---|---|---|---|---|
| click | 4265 | -1 | -1 | -1 | 0 |
| click | 10246 | -1 | 0 | -1 | 0 |
| click | 16246 | 0 | 1 | 0 | 1 |
| click | 22247 | -1 | 0 | -1 | 0 |
| doubleclick | 22747 | -1 | 0 | -1 | 0 |
| click | 28245 | 0 | 1 | 0 | 1 |
| click | 34245 | -1 | 0 | -1 | 0 |
| drag start | 34745 | 0 | 1 | 0 | 1 |
| drag end | 35826 | -1 | 0 | -1 | 0 |
| click | 40245 | 0 | 1 | 0 | 1 |
| click | 46245 | -1 | 0 | -1 | 0 |
| click | 52246 | -1 | 0 | -1 | 0 |
| click | 58245 | 0 | 1 | 0 | 1 |
| doubleclick | 58745 | -1 | 0 | -1 | 0 |
| click | 64246 | -2 | -1 | -2 | -1 |
| click | 70245 | -1 | 0 | -1 | 0 |
| drag start | 70745 | -1 | 0 | -1 | 0 |
| drag end | 71774 | -1 | 0 | -1 | 0 |
| click | 76245 | -1 | 0 | -1 | 0 |
| click | 82245 | -1 | 0 | -1 | 0 |
| click | 104745 | 0 | 1 | 0 | 1 |
| click | 110746 | 0 | 1 | 0 | 1 |

### 10-minute mic runs (earlier, before the fixes above)

**Early mic stops: none recurred.** Two 10-minute mic-only runs (`scripts/mic-run.sh 600 a|b`, run one after the
other), both complete, `ended_early` false, `incidents` empty:

| run | received_ms | last_buffer_offset_ms | recorded_span_ms | frames at 48 kHz |
|---|---|---|---|---|
| a | 600300 | 600450 | 600194 | 28814400 |
| b | 600400 | 600526 | 600297 | 28819200 |

The final recording's audio was also whole. In M0 two of
four Swift runs stopped at 30 s and 86 s with no cause found; Cameron suspected AirPods changing the input list.
With AirPods out, no run here stopped early (two mic runs and the final recording). That fits his theory but does not prove it: M0's cause was
never observed, and the config-change check has not fired yet. The watchdog, which did not run
in runs a and b, did run in the final recording and logged nothing.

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
- In the first recording's final run the fixture script ran about 9 s late after the secure-input step, so the pause and
  resume chords were 0.84 s apart instead of 5 s. The privacy checks still held. The cause was timer leeway ("Fixed after review").

**Run 5 (second recording, head `317b204`): failed, and recorded the real screen.** The fixture's window never
showed on the recorded display, where another app was full screen. The synthetic input went to that app, and the video
held 126 s of the real screen with room audio. Every one of its 3534 frames was bright (luma mean 212 to 217), from
before the first click. The overlay check was stopped, and the video and every rendered frame deleted; no frame was
viewed. The likely cause is that the window did not ask to appear over a full-screen app [inferred].

Changed since:

- `synth` uses the accessory activation policy and `canJoinAllSpaces` + `fullScreenAuxiliary`.
- Before `up` (so before the recorder starts), before every press, move, key and scroll, and five times a second, it
  requires its window to be on the visible Space and topmost at the target point, and itself to be active. Otherwise
  it releases a held button and exits, and the session script stops the recorder. Active alone is not enough: the
  ledger of run 5 shows `synth` active at the start. A test covers the decision, not the AppKit calls.
- `m1-session.sh` stops on a failed build, and leaves no video or rendered frame however it ends
  (`scripts/test-session.sh`, stand-ins, no capture: 6 of 6 cases pass).

Its overlay offsets were not measured.

**Before the final recording**, with no input and no recording: `synth` ran alone over a full-screen window from a throwaway app. Its
window was topmost on the main display in the system's window list, it stayed up for 8 s, and its truth log was empty.
When that app took focus afterwards, `synth` exited with "another app is active". The final recording then ran once, with no failure.

One guard was added before the final recording: `synth` now also stops if its global monitor sees a mouse press, which means the
press reached another app. No press did, so this path has **not** run [unverified].

## TEL-5: the file as recorded (2026-12-16)

The M1 numbers above were measured on a 30 fps copy of `video.mp4`. On the file itself they did not hold.

### Playback of a sparse file (no capture)

`scripts/playback-check.py` plays an 18 s synthetic clip in real time in mpv 0.42.0 and VLC 3.0.24, never resampled,
through outputs that write each picture shown (mpv `--vo=kitty` to a pipe, VLC y4m), so no window opens. Neither player
redrew subtitles between video frames: VLC wrote repeat pictures on a still screen with the old subtitles on them.
Time of the video frame on which each mark appeared and went, three runs, identical:

| mark (ASS on to off, ms) | frames only on screen changes: on / off | a frame every 1/30 s: on / off |
|---|---|---|
| click ring, 3030 to 3430 | +170 / +1570 | +3 / +3 to +37 |
| typed text, 6000 to 8000 | never shown | +0 to +67 / +0 |
| click ring, 11030 to 11430 | +37 / +3570 | +3 / +3 to +37 |

mpv and VLC gave the same sparse numbers. The values above 33 ms in the second column came with mpv writing about 410
of 540 pictures (its pipe output skips some), and VLC stayed within 33 ms. A real player window was not measured.

### The fix

`VideoTrack` repeats the last screen frame so that there is a picture at least every 1/30 s, live, 100 ms behind the
clock. A real frame keeps its own time, and new content is never shown before it (a busy writer did that in a first
version; a test covers it). At stop the track is filled and ended where the audio ends; `manifest.video.duration_ms`
and `frames` are the file's. During a pause the last frame from before it is repeated. As before, a screen that changed
during a pause and then stayed still keeps the pre-pause picture until it next changes.

Keyframes are now spaced by time (10 s, at most 300 frames). With the encoder's default they came by frame count,
about one a second at 30 fps, and were over 90% of the file.

Cost, 60 s of 1920x1080 synthetic text in real time on this Mac (AC power, in use), the recorder's H.264 settings,
no audio; CPU is the writing process plus `VTEncoderXPCService`, percent of one core (one run each, with a scratch
harness around `VideoTrack` that is not in the repo):

| screen changes | M1: MB, CPU | 30 fps, default keyframes: MB, CPU | 30 fps, 10 s keyframes (this): MB, CPU |
|---|---|---|---|
| every 2 s | 13.7, 0.3% | 27.0, 4.9% | 23.3, 4.9% |
| every 20 s | 1.2, 0.1% | 27.1, 4.8% | 13.5, 4.7% |

No frame was refused by the writer. A screen that changes all the time already had 30 frames a second and was not
measured. Most of the remaining size on a still screen is the 10 s keyframes and the encoder sharpening the picture
toward its 3 Mbit/s target; a longer interval or lower bitrate would shrink it (not tried).

### 2-minute synthetic session, measured on `video.mp4` as recorded

`scripts/m1-session.sh`, commit `f3c21e3`, Cameron's approval TEL-5 #28307. Screen unlocked, idle 58 minutes, AC
power, no AirPods; Slack, Signal and Messages not running. Video and audio are deleted.

| | value |
|---|---|
| requested duration / manifest `video.duration_ms` | 126 s / 126.240 s |
| video track as presented | 0.000 to 126.240 s, 3806 frames, longest a frame stays up 33 ms |
| audio track as presented (AVFoundation) | 0.000 to 126.239 s |
| `ffprobe` stream durations | video 126.240 s; audio 126.059 s from 0.240 s (counts AAC priming and padding) |
| file size | 2.35 MB (black test window) |
| frames dropped, audio incidents, event tap incidents | 0, none, none |
| ledger / pause / typed while paused or under secure input | 25 events / 5.999 s / none |
| socket lines for the recorder | 0 |

Overlay ring minus visible flash, on the file's own frame times; "within one frame" is at most 34 ms:

| player, overlay | within one frame | min | median | max (ms) |
|---|---|---|---|---|
| mpv, raw | 17/22 | -67 | -33 | 0 |
| mpv, delayed (what the recorder writes) | **22/22** | -33 | 0 | 33 |
| VLC, raw | 21/22 | -67 | -17 | 0 |
| VLC, delayed | **22/22** | 0 | 0 | 33 |

Two VLC renders of the delayed overlay were identical. Flash frame time minus ledger time: median 45 ms, 28 to 69 ms.
The check measures when marks appear. That they also clear on time rests on the 33 ms frame spacing and the synthetic
playback above.

## Overlay check method and limits

`scripts/m1-session.sh` puts up the `synth` fixture (a black window over the whole main display that turns white
while the mouse button is down), records a fixed 2-minute script of synthetic input, then prints `ffprobe` of the
video, the manifest numbers and `scripts/overlay-check.sh`, and deletes the video. The check renders `overlay.ass`,
raw and delayed, over `video.mp4` itself, one picture per frame, in mpv (`--vo=image`, libass) and in VLC (y4m
output). Offsets are the time of the first frame with the ring minus that of the first frame with the flash, within one
rendering. VLC's output starts one frame short here, so each rendering is lined up with the file by its flash frames,
and the check fails if they cannot be. One picture per frame shows what a player draws only because it redraws
subtitles on new frames; `scripts/playback-check.py` is the check of that. One session is a sample, not a distribution.
