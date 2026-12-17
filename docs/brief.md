# telltale: project brief

## Goal
A free, open-source macOS tool that records a session of someone using a product and
produces a bundle an AI agent can read to understand what the user did and when: screen
video, a time-aligned ledger of input events, and a time-synced transcript of spoken
narration. Every event carries a wall-clock timestamp so the ledger can be joined against
application/server logs afterward.

## Why
Cameron records walkthroughs of products he builds and wants to hand an agent the recording
plus a structured account of the interactions, instead of making it infer everything from
pixels.

## Output: the session bundle
```
session-<id>/
  video.mp4          screen recording, mic narration as an AAC track
  ledger.jsonl       one event per line, the source of truth
  transcript.json    sentence-level timestamps
  overlay.ass        subtitle track GENERATED FROM the ledger (keys, clicks, drags)
  manifest.json      clock anchor, display geometry, scale factor, app/versions
  README.md          agent-facing guide to the files above; same text as skills/telltale/SKILL.md
```
The guide's one source is `docs/bundle-readme.md`; `scripts/gen-bundle-readme.sh` generates the
recorder's copy and the skill, and a test fails if either is stale (TEL-27).

Ledger event, minimum fields:
```
t_epoch_ms   wall-clock time (for log joins)
t_video_ms   offset into video.mp4
type         key.type | key.shortcut | mouse.click | mouse.doubleclick |
             mouse.drag | mouse.scroll | app.focus | speech.segment
pos          screen coordinates (plus drag path endpoints)
target       semantic description of what was acted on (see adapters); nullable
text         typed text or transcript text where relevant
source       os | web | ax

only on the types that need them:
pos_end      mouse.drag: where the drag ended
duration_ms  mouse.drag, mouse.scroll, key.type: length of the action
scroll_dx    mouse.scroll: horizontal distance
scroll_dy    mouse.scroll: vertical distance
```

Timing rule: capture one wall-clock anchor at session start, then use the monotonic clock
for all offsets. Never read wall-clock per event.

## Architecture
1. Core recorder (macOS): screen, mic, global key/mouse events, raw-to-action merging
   (keystrokes into typed text, down/move/up into drags).
2. Semantic adapters that fill in `target`:
   - Native adapter: on each click/drag, query the macOS Accessibility API for the element
     under the cursor (role, title, label, owning app/window). **First priority.**
   - Web adapter: a small injectable script (evaluate rrweb first) that emits DOM-level
     events with element selector, role, and accessible name, stamped with the same clock
     so they merge by timestamp.
3. Post-processing: Whisper transcription with sentence timestamps, ledger merge, overlay
   generation. The overlay is always derived from the ledger, never captured separately,
   so the two cannot disagree.
4. Agent-facing reader: a CLI (and later an MCP server) answering "what happened between
   t1 and t2" and "show me the events around this log line".

## Milestone 0: build-vs-adopt spike (settled: thin Swift recorder, Swift reader; see decisions.md)
Evaluate openadapt-capture (MIT; SQLite events + mp4 + optional Whisper audio) as the core
recorder. Verify from its current source and docs, not from this brief: macOS reliability,
timestamp precision, drag handling, audio sync drift over a 10-minute session, maintenance
activity, licence. Compare against a thin native Swift recorder (ScreenCaptureKit +
CGEventTap). Also read how Reframed and Screenize store cursor/keystroke data for ideas.
Settle whether the reader CLI is Swift or Rust. Deliver a short decision memo with a
recommendation and stop for Cameron's sign-off.

## Later milestones, each with a demoable result
- **M1** Core capture produces a valid bundle from a 2-minute session; overlay renders in
  mpv/VLC and lines up with visible clicks within one frame.
- **M2** Transcript merged into the ledger; narration aligns to sentence level, within ~200 ms.
- **M3** Web adapter: on a test page, every click has a meaningful `target`. The test page
  can be docket, which has rrweb behind a user-enabled feature flag.
- **M4** Native adapter: same test against a stock macOS app. May run before M3, since
  accessibility targets are the first join.
- **M5** Reader CLI + a worked example joining a ledger to a sample log file. The first
  join is against accessibility targets.

## Constraints
- macOS only for now. Keep platform code behind an interface, but do not build for other
  platforms.
- Licence Apache-2.0; for dependencies see `docs/decisions.md`, "Open-source dependencies are fine, copyleft
  included" (2026-12-15). No source-available or commercial-licence dependencies.
- Fully local. No network calls at record or process time.
- Privacy: recording only between explicit start and stop; a pause hotkey; never log
  keystrokes while macOS secure input is active; a redaction pass option for typed text.
  No real recordings in the repository: it is mirrored publicly.
- Capture requires Screen Recording, Input Monitoring, and Accessibility permissions
  granted by a human on a real Mac. Agents cannot grant these. At a step that needs them,
  prepare everything, write exact instructions for Cameron, and move on to work that does
  not depend on it.
- Target machine: MacBook Pro 13-inch (M1, 2020), 8 GB, macOS Tahoe 26.5.2, Swift 6.3.3
  (Command Line Tools; no full Xcode).

## Non-goals
Video editing, zoom effects, polished demo output, always-on background recording, cloud
sync, Windows/Linux.

## How to work
- Keep the decisions log in [decisions.md](decisions.md): what was decided, why, what was
  rejected. Read it at the start of every run.
- Smallest thing that satisfies each milestone; no speculative abstractions.
- Test timing claims with measurements, and include the numbers in reports.
- Stop and ask at: the M0 decision, any licence question, any schema change after M1.
- End each run with: done, next, blocked-on-Cameron.

## Settled
- Repository: GitLab cam5/telltale (main), GitHub cam5/telltale (public mirror).
- Language: Swift for the recorder and the reader CLI (M0, decisions.md).
- First log join: accessibility targets.
