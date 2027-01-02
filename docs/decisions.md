# Decisions

Newest last. Each entry: date, decision, why, what was rejected, and where it was settled.
Read this before reopening anything.

## 2026-12-15: Name is telltale
Why: a telltale is the strip of yarn that shows a sailor what the wind is doing, and an old
word for a device that records activity; the bundle is the user's "story".
Rejected: slate, hansard, witness, cuesheet, gloss.
Settled: Cameron, root sidechat.

## 2026-12-15: Swift for the recorder
Why: first-class ScreenCaptureKit, AVFoundation, CGEventTap and Accessibility API access;
WhisperKit (MIT) runs Whisper on the Neural Engine. Performance does not separate Swift and
Rust here: the hot path is in Apple's frameworks either way.
Rejected for now: Rust for capture (objc2 bindings, unsafe delegate callbacks). Whether the
reader CLI is Swift or Rust is left to the M0 memo.
Settled: Cameron, root sidechat.

## 2026-12-15: Licence Apache-2.0
Why: permissive, with an explicit patent grant. Dependencies must be compatible (MIT, BSD,
Apache-2.0, ISC and similar); no source-available or commercial-licence dependencies.
Settled: Cameron, root sidechat.

## 2026-12-15: GitLab is the main copy; GitHub is a public mirror from day one
Why: not monetised, open source. Merge requests and issues happen on GitLab.
Settled: Cameron, root sidechat.

## 2026-12-15: Accessibility targets are the first join
Why: Cameron's first use. The native adapter (Accessibility API) comes before the web
adapter; M4 may run before M3.
Settled: Cameron, root sidechat.

## 2026-12-15: Web adapter test page can be docket
Why: Cameron is adding rrweb to docket behind a user-enabled feature flag, so M3 can use
docket's pages instead of a throwaway React page.
Settled: Cameron, root sidechat.

## 2026-12-15: Sentence-level timestamps are enough
Why: word-level sync is not needed, so openadapt-capture's sentence segments no longer conflict;
M2's target is sentence alignment.
Rejected: word-level timestamps.
Settled: Cameron, root sidechat.
Recorded: TEL-2 #27486.

## 2026-12-15: No FLAC; audio may be compressed after transcription
Why: root suggested the mic as an AAC track inside `video.mp4` (one container clock, one file
fewer), with any PCM needed for transcription kept only until it has run. The M0 memo says whether
that holds for each candidate.
Rejected: `audio.flac` as a separate file.
Settled: Cameron, root sidechat.
Recorded: TEL-2 #27486.

## 2026-12-15: Thin Swift recorder; reader CLI in Swift
Why: structure. AAC in `video.mp4` on one container clock, secure-input handling in a tap we
own, no Python runtime. The timing numbers do not separate the
candidates (both under one 60 fps frame).
Rejected: openadapt-capture as the core; Rust for the reader CLI.
Settled: Cameron, TEL-2 #27579.
Recorded: TEL-2 #27579.

## 2026-12-15: Open-source dependencies are fine, copyleft included
Why: Cameron: "I'd be fine if this had to be GPL tbh go ahead w whatever deps". Covers MPL, LGPL and GPL, and a model
download once at install time. No network at record or process time still holds. The project stays Apache-2.0 until a
dependency forces a change.
Rejected: permissive-only dependencies; ruling out openadapt-capture on licence.
Settled: Cameron, TEL-3.
Recorded: TEL-3 #28152.

## 2026-12-15: Ledger fields are fixed as merged in M1
The fields are the brief's minimum (`t_epoch_ms`, `t_video_ms`, `type`, `pos`, `target`, `text`, `source`) and, on the
types that need them, `pos_end`, `duration_ms`, `scroll_dx` and `scroll_dy`.
Why: the brief makes any schema change after M1 Cameron's call, and these are the M1 schema.
Rejected: holding the merge for TEL-5.
Settled: Cameron, TEL-2 #28296.
Recorded: TEL-2 #28296.

## 2026-12-16: Repeated frames keep the overlay on time
Decision: the recorder keeps a frame at least every 1/30 s, with keyframes 10 s apart.
Why: without the repeats, typed text never showed on a still screen and click rings cleared
1.5 to 3.6 s late.
Cost accepted: on a still 1080p screen, 13.5 MB a minute (was 1.2) and 4.7% of one core (was 0.1%).
Rejected: holding the merge to try fewer keyframes or a lower bitrate.
Settled: Cameron, TEL-5 #28656.

## 2026-12-16: Ledger `target` is an object
Decision: `target` on clicks and drags is an object with `app`, `role`, `title` and `window`, or null.
Why: a log join compares the fields directly, and the web adapter can add a `selector` key.
Rejected: one string, which needs escaping rules because titles can hold any separator.
Settled: Cameron, TEL-6 #28659.

## 2026-12-16: BlackHole is not evidence that an input works
Decision: audio input tests use a physical microphone. BlackHole stays out of run scripts and is not proof that `--input` works.
Why: Cameron: "Blackhole is an audio routing trick not a real input, don't rely on that".
Rejected: a virtual loopback device as the test input.
Settled: Cameron, TEL-14 #28886.
Recorded: TEL-14 #28886.

## 2026-12-17: The network rule is about recordings and metadata
Decision: the app never moves a recording or its metadata across the network. Models download only when the user clicks Install. Reading FluidAudio's shared model folder needs no download.
Why: Cameron said "no network at record or process time" is not an iron law; the line is recordings and metadata.
Rejected: the older wording, which would have ruled out a model download.
Settled: Cameron, TEL-20 #30340.
Recorded: TEL-20.

## 2026-12-17: One transcriber interface, three drivers
Decision: transcription uses one interface with three drivers (command, model folder, click-to-install) feeding one sentence splitter and the 200 ms alignment check.
Rejected: Whisper-only.
Settled: Cameron, TEL-20 #30340.
Recorded: TEL-20.

## 2026-12-17: Default Whisper model is small.en-q5_1
Decision: the Install button downloads `small.en-q5_1` (190 MB). `base.en-q5_1` (60 MB) is offered as a light model only while no model is installed.
Why: only the small models split sentences as Parakeet does (8 sentences); quantising cost nothing visible; it peaks at 554 MB with a 2.44 s warm run on the 8 GB Mac.
Rejected: `base.en-q5_1` as the default (4 sentences, 366 ms edge error); full `small.en` (487 MB for the same result).
Settled: Cameron, TEL-23 #30449.
Recorded: TEL-23.

## 2026-12-17: Transcriber and permissions live in a Settings window; the app is not menu bar only
Decision: the transcriber choice (Whisper state and Install, Parakeet v3) and the four permissions live in one Settings window, opened from "Settings…" in the menu. The app shows in the Dock and Cmd-Tab; closing the window leaves the menu bar item running.
Why: Cameron asked for the transcription model to have its own window, with the permissions folded in, and for the app to leave menu bar only mode (TEL-25 #30515).
Rejected: top-level menu items (the first version of !15) and a submenu.
Existing-model discovery (FluidAudio's Parakeet) sits under an Advanced header, collapsed, and runs only on a click: "Scan for models" reads FluidAudio's folder, "Choose folder…" takes any Parakeet v3 folder. Cameron, TEL-25 #30539. Rejected: scanning at launch, and showing Parakeet at top level.
Settled: Cameron, TEL-25 #30515.
Recorded: TEL-25.

## 2026-12-17: Every bundle carries an agent guide, README.md
Decision: the recorder writes `README.md` into each bundle from one source, `docs/bundle-readme.md`. The same text ships as `skills/telltale/SKILL.md` (generated, with frontmatter). Eval arms B and C stage `README.md` (was `AGENT.md`).
Why: an agent handed a bundle with no other context needs to know which file is the source of truth and how to read it; arm B tests what we ship and arm C can hill-climb the text (Cameron, TEL-27).
Rejected: a hand-kept copy in each place, which drifts.
Settled: Cameron, root sidechat, TEL-27.
Recorded: TEL-27.

## 2026-12-29: Zipping each session is a setting; Finder reveals the zip and the menu bar shows progress
Decision: zipping each session is an off-by-default setting. When on, Finder opens on the session's parent folder with the zip selected, and the menu bar icon shows "Pending…" then "Zipping…" beside it, then a checkmark that holds about 1 s and fades out over about 1 s. A failed zip shows a brief failure mark and opens no Finder window. The recording icon always wins over this status.
Why: Cameron asked for it.
Rejected: deleting the folder after zipping; zipping by default.
Settled: Cameron, TEL-29 #47442.
Recorded: TEL-29.

## 2026-12-17: Bundle eval: three cases on a demo app, three arms
Decision: three cases (feature proposal, bug repro, walkthrough), recorded against a throwaway demo app "Pantry" with server logs. Arms: A video only, B full bundle, C bundle without video. Results go to Langfuse, with a report in the repo.
Why: measure what the bundle buys an agent over the recording alone; arm C also serves to improve the guide.
Rejected: 5 to 8 fixtures, as in the opening entry (TEL-26 #30586).
Settled: Cameron, TEL-26 #30588 and #30594.
Recorded: TEL-26.
