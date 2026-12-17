import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia
import CoreGraphics
import Carbon.HIToolbox
import AppKit
import TelltaleCore

public struct Options {
    public init() {}
    public var out = ""
    public var duration: Double?
    public var redact = false
    public var mic = true
    public var screen = true
    public var input: AudioInputDevice?            // chosen with --input; nil records the system default
}

let pauseHotkey = "ctrl+opt+cmd+p"

public final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    let opt: Options
    var captures: Bool { opt.screen || opt.mic }   // false: a session with no video.mp4
    let anchor = Anchor()
    let lock = NSLock()
    var raw: [RawEvent] = []                 // main thread only
    var paused = false, finishing = false
    var pauses: [Pause] = [], pauseStart: Double?
    var secureDropped = 0
    var tapIncidents: [String] = []
    var tap: CFMachPort?
    var targets: TargetReader?               // nil without Accessibility, or with --no-screen
    var tapDownMaxMs = 0.0                   // longest the tap callback took for a mouse-down

    // writer
    var writer: AVAssetWriter!; var vIn: AVAssetWriterInput?; var aIn: AVAssetWriterInput?
    var video: VideoTrack?
    let videoQueue = DispatchQueue(label: "tt.video")
    var frameTimer: DispatchSourceTimer?
    var sessionStartNs: UInt64?              // host ns of the first video frame (or first audio, if no screen)
    var stream: SCStream?
    var display: SCDisplay?; var scale = 1.0; var vw = 0, vh = 0

    // audio
    let engine = AVAudioEngine()
    var aRate = 0.0, aChannels = 0, aFrames: Int64 = 0
    var aNotAccepted = 0                     // mic buffers the writer did not take
    var resumedNs: UInt64 = 0                // a buffer that starts before this was captured during a pause
    var aFirstNs: UInt64 = 0, aLastNs: UInt64 = 0
    var aEndNs: UInt64 = 0                   // end of the last buffer the AAC track took
    var aIncidents: [AudioIncident] = []
    var aStalled = false, aDead = false
    var aInput: AudioInputDevice?            // the input recorded, for the manifest
    var inputUnit: AUAudioUnit?              // set with a chosen input only: says which device the engine is on
    var watchdog: DispatchSourceTimer?
    public var durationTimer: DispatchSourceTimer?
    /// Called on the main thread each time pause changes, from the hotkey or from `pause()`/`resume()`.
    public var onPauseChange: ((Bool) -> Void)?
    /// Peak level of the buffers this recorder takes from the mic: the menu's meter reads it, so there is no second tap.
    public let level = LevelTracker()
    public var isPaused: Bool { lock.withLock { paused } }

    public init(_ o: Options) { opt = o }

    func off(_ ns: UInt64) -> Double { anchor.ms(ns) }
    func nowOff() -> Double { off(nowNs()) }

    // MARK: start
    public func start() async throws {
        if opt.mic { try selectInput() }         // first: a device that cannot be used stops here, with nothing written
        try FileManager.default.createDirectory(atPath: opt.out, withIntermediateDirectories: true)
        guard captures else {
            lock.withLock { sessionStartNs = nowNs() }
            warn("recording to \(opt.out); nothing is captured"); return
        }
        writer = try AVAssetWriter(outputURL: URL(fileURLWithPath: opt.out + "/video.mp4"), fileType: .mp4)
        writer.movieTimeScale = 1000

        if opt.screen {
            let content = try await SCShareableContent.current
            let id = CGMainDisplayID()
            guard let d = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else { throw Err("no display") }
            display = d
            scale = Double(NSScreen.screens.first?.backingScaleFactor ?? 2)
            vw = d.width; vh = d.height          // points: ledger coordinates map 1:1
            let cfg = SCStreamConfiguration()
            cfg.width = vw; cfg.height = vh; cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            cfg.showsCursor = true; cfg.queueDepth = 6
            let v = AVAssetWriterInput(mediaType: .video, outputSettings: VideoTrack.settings(width: vw, height: vh))
            v.expectsMediaDataInRealTime = true; writer.add(v); vIn = v
            video = VideoTrack(input: v, writer: writer)
            if opt.mic { try addAudioInput() }
            guard writer.startWriting() else { throw Err("writer: \(writer.error?.localizedDescription ?? "?")") }
            let s = SCStream(filter: SCContentFilter(display: d, excludingWindows: []), configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
            stream = s
            try await s.startCapture()
            // Wait for the first frame so no input event precedes the video timeline.
            for _ in 0..<100 { if lock.withLock({ sessionStartNs != nil }) { break }; try await Task.sleep(nanoseconds: 50_000_000) }
            guard lock.withLock({ sessionStartNs != nil }) else { throw Err("no video frame within 5 s") }
            frameTimer = repeatingTimer(every: Double(VideoTrack.stepNs) / 1e9, queue: videoQueue) { [weak self] in
                guard let self else { return }
                self.lock.lock(); defer { self.lock.unlock() }
                if !self.finishing { self.video?.tick(nowNs: nowNs()) }
            }
        } else {
            if opt.mic { try addAudioInput() }
            guard writer.startWriting() else { throw Err("writer: \(writer.error?.localizedDescription ?? "?")") }
        }
        if opt.mic { try startAudio() }
        guard opt.screen else { watchdog = repeatingTimer(every: 1, queue: .main) { [weak self] in self?.checkAudio() }
            warn("audio-only recording to \(opt.out); no input is recorded"); return }
        if AXIsProcessTrusted() {
            targets = TargetReader(now: { nowNs() }, lookup: systemTargetLookup(redact: opt.redact))
        } else { warn("targets: Accessibility is not granted to this app; clicks and drags will have target null") }
        try startTap()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, !self.paused, !self.finishing, let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            var e = RawEvent(kind: .focus, t: self.nowOff()); e.chars = app.localizedName ?? app.bundleIdentifier ?? "?"; self.raw.append(e)
        }
        if let app = NSWorkspace.shared.frontmostApplication {   // the app in front at start
            var e = RawEvent(kind: .focus, t: nowOff()); e.chars = app.localizedName ?? "?"; raw.append(e)
        }
        watchdog = repeatingTimer(every: 1, queue: .main) { [weak self] in self?.checkAudio() }
        warn("recording to \(opt.out); stop with Ctrl-C; pause/resume with \(pauseHotkey)")
    }

    // MARK: video
    public func stream(_ s: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid, let video,
              let att = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let st = att[.status] as? Int, st == SCFrameStatus.complete.rawValue else { return }
        let pts = sb.presentationTimeStamp
        lock.lock(); defer { lock.unlock() }
        if sessionStartNs == nil {
            sessionStartNs = UInt64(CMTimeGetSeconds(pts) * 1e9)
            writer.startSession(atSourceTime: pts)
        }
        if paused || finishing { return }
        video.add(sb)
    }
    public func stream(_ s: SCStream, didStopWithError error: Error) { lock.withLock { tapIncidents.append("video stream stopped: \(error.localizedDescription)") } }

    // MARK: audio
    func selectInput() throws {
        guard let chosen = opt.input else { aInput = audioInputs().first(where: \.isDefault); return }
        let unit = engine.inputNode.auAudioUnit
        try unit.setDeviceID(chosen.id)
        inputUnit = unit; aInput = chosen
    }
    /// The format to tap. After a device is set, the engine's output format still has the previous device's rate, and a
    /// tap with that rate fails; the input format is the device's own.
    func micFormat() -> AVAudioFormat {
        opt.input == nil ? engine.inputNode.outputFormat(forBus: 0) : engine.inputNode.inputFormat(forBus: 0)
    }
    func addAudioInput() throws {
        let f = micFormat()
        guard f.sampleRate > 0, f.channelCount > 0 else { throw Err("no audio input device") }
        aRate = f.sampleRate; aChannels = Int(min(f.channelCount, 2))
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: aRate, AVNumberOfChannelsKey: aChannels, AVEncoderBitRateKey: 64_000 * aChannels])
        a.expectsMediaDataInRealTime = true; writer.add(a); aIn = a
    }
    func installTap() {
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: micFormat()) { [weak self] buf, t in self?.audioBuffer(buf, t) }
    }
    func startAudio() throws {
        guard keepChosenInput() else { return }      // it can go while the screen capture starts
        engine.inputNode.removeTap(onBus: 0)         // putting the engine back on the chosen input installs one
        installTap()
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in self?.configChanged() }
        try engine.start()
    }
    /// With a chosen input: ends the audio if the device is gone, and puts the engine back on it if the engine moved.
    /// false = there is no audio to go on with.
    func keepChosenInput() -> Bool {
        guard !lock.withLock({ aDead }) else { return false }
        guard let chosen = opt.input, let unit = inputUnit else { return true }
        switch chosenInput(chosen, engineDevice: unit.deviceID, connected: audioInputs()) {
        case .inUse: return true
        case .lost: loseInput("\(chosen.name) (\(chosen.uid)) is gone; audio ends here"); return false
        case .moved:
            engine.stop(); engine.inputNode.removeTap(onBus: 0)
            do { try unit.setDeviceID(chosen.id) } catch { loseInput("cannot go back to \(chosen.name): \(error); audio ends here"); return false }
            let f = micFormat()
            guard f.sampleRate == aRate, Int(min(f.channelCount, 2)) == aChannels else {
                lock.withLock { aDead = true }; incident("format_changed", "input format differs from the AAC track; audio ends here"); return false
            }
            installTap()
            do { try engine.start(); incident("restarted", "engine put back on \(chosen.name)") } catch { incident("restart_failed", "\(error)") }
            return true
        }
    }
    func loseInput(_ detail: String) {
        lock.withLock { aDead = true }
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        incident("device_lost", detail)
    }
    func audioBuffer(_ buf: AVAudioPCMBuffer, _ t: AVAudioTime) {
        let ns = machToNs(t.hostTime)
        if let ch = buf.floatChannelData, buf.frameLength > 0 {
            level.add(peak: peakSample(ch[0], count: Int(buf.frameLength)), seconds: Double(buf.frameLength) / buf.format.sampleRate)
        }
        // Until the watchdog puts the engine back, a buffer from any other device is written as silence.
        let otherMic = inputUnit.map { $0.deviceID != opt.input?.id } ?? false
        lock.lock(); defer { lock.unlock() }
        if aFirstNs == 0 { aFirstNs = ns }
        aLastNs = ns; aFrames += Int64(buf.frameLength)
        if sessionStartNs == nil, vIn == nil {   // audio-only session: it starts with the first buffer
            guard let sb = pcmSampleBuffer(buf, atNs: ns) else { aNotAccepted += 1; return }
            sessionStartNs = ns; writer.startSession(atSourceTime: sb.presentationTimeStamp)
        }
        guard let a = aIn, let start = sessionStartNs, ns >= start, !finishing, !aDead else { return }
        if appendAudio(buf, atNs: ns, silent: paused || ns < resumedNs || otherMic, to: a, writer: writer) {
            aEndNs = ns + UInt64(Double(buf.frameLength) / buf.format.sampleRate * 1e9)
        } else { aNotAccepted += 1 }
    }
    func incident(_ kind: String, _ detail: String) {
        let i = AudioIncident(t_ms: Int(nowOff().rounded()), kind: kind, detail: detail)
        lock.withLock { aIncidents.append(i) }
        warn("audio: \(kind): \(detail)")
    }
    /// AVAudioEngine stops itself when the input device list or format changes (for example AirPods connecting).
    func configChanged() {
        if opt.input != nil, finishing || !keepChosenInput() { return }
        let f = micFormat()
        // Setting a device posts this once as the engine starts. With a chosen input, a running engine on the right device
        // in the same format has had nothing happen to its audio.
        if opt.input != nil, engine.isRunning, f.sampleRate == aRate, Int(min(f.channelCount, 2)) == aChannels { return }
        let now = opt.input == nil ? audioInputs().first(where: \.isDefault).map { ", default input \($0.name)" } ?? "" : ""
        incident("config_change", "engine running=\(engine.isRunning) input \(f.sampleRate) Hz \(f.channelCount) ch (recording \(aRate) Hz \(aChannels) ch)\(now)")
        guard !finishing else { return }
        if f.sampleRate != aRate || Int(min(f.channelCount, 2)) != aChannels {
            lock.withLock { aDead = true }; incident("format_changed", "input format differs from the AAC track; audio ends here")
            return
        }
        if !engine.isRunning { do { try engine.start(); incident("restarted", "engine restarted after configuration change") } catch { incident("restart_failed", "\(error)") } }
    }
    func checkAudio() {
        guard opt.mic, !finishing, keepChosenInput(), !paused else { return }   // a device can go during a pause
        let last = lock.withLock { aLastNs == 0 ? aFirstNs : aLastNs }
        let silentMs = last == 0 ? nowOff() : (nowOff() - off(last))
        if !engine.isRunning && !aStalled { aStalled = true; incident("engine_stopped", "engine not running, last buffer \(Int(silentMs)) ms ago")
            if (try? engine.start()) != nil { incident("restarted", "engine restarted by watchdog") } }
        else if silentMs > 2000 && !aStalled { aStalled = true; incident("stall", "no audio buffer for \(Int(silentMs)) ms") }
        else if silentMs <= 2000 && aStalled && engine.isRunning { aStalled = false }
    }

    // MARK: input tap
    func startTap() throws {
        let mask: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel, .keyDown]
        let m = mask.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let cb: CGEventTapCallBack = { _, type, ev, ref in
            Unmanaged<Recorder>.fromOpaque(ref!).takeUnretainedValue().handle(type, ev); return Unmanaged.passUnretained(ev)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: m,
                                        callback: cb, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            throw Err("cannot create the event tap: Input Monitoring or Accessibility missing for this app")
        }
        tap = t
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }
    func mods(_ f: CGEventFlags) -> Mods {
        var m: Mods = []
        if f.contains(.maskShift) { m.insert(.shift) }; if f.contains(.maskControl) { m.insert(.ctrl) }
        if f.contains(.maskAlternate) { m.insert(.opt) }; if f.contains(.maskCommand) { m.insert(.cmd) }
        return m
    }
    func handle(_ type: CGEventType, _ ev: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            guard let note = tapDisabledIncident(byTimeout: type == .tapDisabledByTimeout, finishing: lock.withLock({ finishing }), atMs: Int(nowOff())) else { return }
            tapIncidents.append(note)
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }; return
        }
        let t = off(ev.timestamp)                     // kernel event time: CGEvent stamps are already ns on the mach clock
        if type == .keyDown {
            let code = Int(ev.getIntegerValueField(.keyboardEventKeycode))
            if code == kVK_ANSI_P && mods(ev.flags) == [.ctrl, .opt, .cmd] { togglePause(t); return }
        }
        if paused || finishing { return }
        var e = RawEvent(kind: .down, t: t)
        e.x = ev.location.x; e.y = ev.location.y
        switch type {
        case .leftMouseDown:
            e.kind = .down; e.clickState = Int(ev.getIntegerValueField(.mouseEventClickState))
            // Read at the press: most controls act on the release, so the element is still there. Queued, not waited for.
            let began = nowNs()
            targets?.read(id: raw.count, x: e.x, y: e.y, eventNs: ev.timestamp)
            tapDownMaxMs = max(tapDownMaxMs, Double(nowNs() - began) / 1e6)
        case .leftMouseUp: e.kind = .up; e.clickState = Int(ev.getIntegerValueField(.mouseEventClickState))
        case .leftMouseDragged: e.kind = .drag
        case .scrollWheel:
            e.kind = .scroll
            e.dy = Double(ev.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)); e.dx = Double(ev.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
        case .keyDown:
            // Privacy: while secure input is on (password fields) nothing about the key is stored, only a count.
            if IsSecureEventInputEnabled() { secureDropped += 1; return }
            e.kind = .key; e.keyCode = Int(ev.getIntegerValueField(.keyboardEventKeycode)); e.mods = mods(ev.flags)
            var n = 0; var buf = [UniChar](repeating: 0, count: 8)
            ev.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &n, unicodeString: &buf)
            e.chars = String(utf16CodeUnits: buf, count: n).filter { !$0.isNewline && ($0.unicodeScalars.first.map { $0.value >= 32 && $0.value != 127 } ?? false) }
        default: return
        }
        raw.append(e)
    }
    func togglePause(_ t: Double) {
        lock.lock(); paused.toggle(); let p = paused
        if !p { resumedNs = anchor.ns + UInt64(max(0, t) * 1e6) }
        lock.unlock()
        targets?.setPaused(p)
        onPauseChange?(p)
        if p { pauseStart = t; warn("paused") } else { pauses.append(Pause(start_ms: Int(pauseStart ?? t), end_ms: Int(t))); pauseStart = nil; warn("resumed") }
    }

    /// The same toggle as the hotkey, for a menu. Main thread only, like the tap.
    public func pause() { if !isPaused { togglePause(nowOff()) } }
    public func resume() { if isPaused { togglePause(nowOff()) } }

    // MARK: stop
    /// Undoes a `start()` that threw part-way, or gave up: stops whatever capture is already running and writes no bundle.
    public func abort() async {
        watchdog?.cancel(); frameTimer?.cancel()
        lock.withLock { finishing = true }
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        stopAudioEngine()
        try? await stream?.stopCapture()
        videoQueue.sync {}
        if let w = writer, w.status == .writing { w.cancelWriting() }
    }
    /// Stops the engine whatever ended the audio: `format_changed` from `configChanged` leaves it running with the
    /// mic open, and an app that outlives the session would keep the mic indicator on. Both calls are no-ops when the
    /// engine is already stopped and the tap already removed.
    func stopAudioEngine() {
        guard opt.mic else { return }
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
    }
    public func stop() async throws {
        let stopNs = nowNs(); let stopOff = off(stopNs)
        watchdog?.cancel(); frameTimer?.cancel()
        lock.withLock { finishing = true }
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        stopAudioEngine()
        try? await stream?.stopCapture()
        if let p = pauseStart { pauses.append(Pause(start_ms: Int(p), end_ms: Int(stopOff))) }
        let startNs = lock.withLock { sessionStartNs } ?? stopNs
        videoQueue.sync {}      // `finishing` is set: after this nothing else touches the video track
        let early = opt.mic && (aDead || aLastNs == 0 || stopOff - off(aLastNs) > 2000)
        let endNs = sessionEndNs(stopNs: stopNs, audioEndNs: aEndNs, audioEndedEarly: early)
        if captures {
            if let video { video.close(atNs: endNs) } else { writer.endSession(atSourceTime: CMTime(value: Int64(endNs), timescale: 1_000_000_000)) }
            vIn?.markAsFinished(); aIn?.markAsFinished()
            await writer.finishWriting()
            if writer.status != .completed { throw Err("writer: \(writer.error?.localizedDescription ?? "status \(writer.status.rawValue)")") }
        }

        if let targets {
            let r = targets.finish()
            for (i, t) in r.targets { raw[i].target = t }
            warn(targetSummary(r.timings, unanswered: r.unanswered, tapMaxMs: tapDownMaxMs))
        }
        let vStart = off(startNs)
        let clock = SessionClock(anchorEpochMs: anchor.epochMs, videoStartMs: vStart)
        let ledger = mergeEvents(raw.sorted { $0.t < $1.t }, clock: clock, redact: opt.redact)
        let w = opt.screen ? vw : 1920, h = opt.screen ? vh : 1080
        try ledgerJSONL(ledger).write(toFile: opt.out + "/ledger.jsonl", atomically: true, encoding: .utf8)
        try makeASS(ledger, width: w, height: h).write(toFile: opt.out + "/overlay.ass", atomically: true, encoding: .utf8)
        try bundleReadme.write(toFile: opt.out + "/README.md", atomically: true, encoding: .utf8)

        let lastOff = aLastNs == 0 ? -1 : Int(off(aLastNs).rounded())
        let span = aLastNs > aFirstNs ? Int(Double(aLastNs - aFirstNs) / 1e6) : 0
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let m = Manifest(
            session_id: URL(fileURLWithPath: opt.out).lastPathComponent, tool: "telltale 0.1", os_version: ProcessInfo.processInfo.operatingSystemVersionString,
            anchor: .init(wall_epoch_ms: anchor.epochMs, wall_iso: iso.string(from: Date(timeIntervalSince1970: Double(anchor.epochMs) / 1000)),
                          clock: "mach_absolute_time offsets from this wall-clock read; no other wall-clock reads"),
            display: .init(id: display?.displayID ?? 0, width_pt: vw, height_pt: vh, scale_factor: scale, origin_x: 0, origin_y: 0),
            video: .init(file: captures ? "video.mp4" : "", width: vw, height: vh, start_offset_ms: vStart, duration_ms: Int((off(endNs) - vStart).rounded()), frames: video?.frames ?? 0, dropped_writer_not_ready: video?.notReady ?? 0),
            audio: .init(enabled: opt.mic, codec: "aac", sample_rate: aRate, channels: aChannels, frames_received: aFrames,
                         received_ms: aRate > 0 ? Int(Double(aFrames) / aRate * 1000) : 0, recorded_span_ms: span, last_buffer_offset_ms: lastOff,
                         ended_early: early, buffers_not_accepted: aNotAccepted, incidents: aIncidents,
                         input: aInput.map { .init(uid: $0.uid, name: $0.name, selection: opt.input == nil ? "default" : "chosen") }),
            pauses: pauses, privacy: .init(redact_text: opt.redact, secure_input_keys_dropped: secureDropped, pause_hotkey: pauseHotkey),
            event_tap_incidents: tapIncidents, ledger_events: ledger.count,
            files: (captures ? ["video.mp4"] : []) + ["ledger.jsonl", "overlay.ass", "manifest.json", "README.md"])
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(m).write(to: URL(fileURLWithPath: opt.out + "/manifest.json"))
        try (bundleReadme + "\n").write(toFile: opt.out + "/README.md", atomically: true, encoding: .utf8)
        warn("done: \(ledger.count) events, \(video?.frames ?? 0) frames, audio ended_early=\(early), incidents=\(aIncidents.count), buffers not accepted=\(aNotAccepted)")
    }
}

public struct Err: Error, CustomStringConvertible { public let description: String; init(_ s: String) { description = s } }

/// The files the recorder lists in manifest.json: the ones it wrote (transcript.json comes later, from `transcribe`).
public func manifestFiles(captures: Bool) -> [String] {
    (captures ? ["video.mp4"] : []) + ["ledger.jsonl", "overlay.ass", "README.md", "manifest.json"]
}
