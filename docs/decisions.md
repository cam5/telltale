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
