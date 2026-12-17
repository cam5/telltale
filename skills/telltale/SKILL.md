---
name: telltale
description: Read a Telltale session bundle (ledger.jsonl, transcript.json, video.mp4, manifest.json): a screen recording with a structured log of the clicks, keys and narration. Use when handed a folder named session-* or asked what happened in a recording.
---

# Telltale session bundle

You have been handed a recording of someone using a computer, made by Telltale. This folder is the
whole recording. Read this file first, then work from the files below. Nothing here needs a network.

## Files

- `ledger.jsonl`: one JSON event per line, in time order. This is the source of truth for what the
  person did. Start here.
- `transcript.json`: what the person said, as `{"segments": [{"start_ms", "end_ms", "text"}]}`.
  The same sentences also appear in the ledger as `speech.segment` events. Missing when nothing
  was transcribed (no microphone, or transcription not run): then there is no narration to read.
- `video.mp4`: the screen, with the narration as its audio track. Absent when the screen was not
  recorded.
- `overlay.ass`: subtitles drawn from the ledger (keys, clicks, drags). A view of the ledger for
  humans watching the video; read the ledger instead.
- `manifest.json`: session start time, display size and scale, which files exist, and how the
  recording went (audio incidents, pauses, dropped frames).

## Reading the ledger

Every event has `t_epoch_ms` (wall clock, for joining to server logs), `t_video_ms` (milliseconds
into `video.mp4`), `type`, `pos`, `target`, `text` and `source`. Fields that do not apply are null.

Types:

- `mouse.click`, `mouse.doubleclick`: `pos` is the point on screen; `target` says what was under it.
- `mouse.drag`: `pos` to `pos_end`, with `duration_ms`.
- `mouse.scroll`: `scroll_dx`, `scroll_dy`, `duration_ms`.
- `key.type`: text typed in one run, in `text`, with `duration_ms`.
- `key.shortcut`: a key chord such as `cmd+s`, in `text`.
- `app.focus`: the app that came to the front, in `text`.
- `speech.segment`: one spoken sentence, in `text`.

`target` is an object `{app, role, title, window}` or null. `role` is the macOS accessibility role
(`AXButton`, `AXTextField`); `title` is the element's label. Null means nothing answered for that
click, not that nothing was there. `source` is `os` for everything the recorder saw itself.

## How to use it

- Pair what was said with what was done: find the `speech.segment` and read the events around its
  `t_video_ms`. Narration usually comes a little before or after the action it describes.
- Answer "what happened" from the ledger and transcript first. Open the video only for what they
  cannot say (layout, colour, an error that was shown but not clicked). To see a moment, extract a
  frame at `t_video_ms` with `ffmpeg -ss <seconds> -i video.mp4 -frames:v 1 out.png`.
- To join to another log, convert `t_epoch_ms` to that log's clock. Do not use `t_video_ms` for it.
- Positions are in screen points. `manifest.json` has the display size and scale factor for
  converting to video pixels.

## Limits

- Keys typed while macOS secure input is on (password fields) are dropped, and `manifest.json`
  counts them. If the session was recorded with text redaction, `key.type` text reads `[redacted]`.
- The person can pause recording; `manifest.json` lists the pauses. Do not read a gap in the
  ledger inside a pause as inactivity.
- Transcripts can mishear. Treat a surprising word as a guess and check it against the ledger.
- If the manifest reports audio incidents or `ended_early`, narration may be missing at the end.
- Say what you could not tell. Do not invent events that are not in the ledger.
