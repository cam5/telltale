import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia
import CoreGraphics
import Carbon.HIToolbox
import AppKit
import TelltaleCore

struct Options {
    var out = ""
    var duration: Double?
    var redact = false
    var mic = true
    var screen = true
}

let pauseHotkey = "ctrl+opt+cmd+p"

final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    let opt: Options
    let anchor = Anchor()
    let lock = NSLock()
    var raw: [RawEvent] = []                 // main thread only
    var paused = false, finishing = false
    var pauses: [Pause] = [], pauseStart: Double?
    var secureDropped = 0
    var tapIncidents: [String] = []
    var tap: CFMachPort?

    // writer
    var writer: AVAssetWriter!; var vIn: AVAssetWriterInput?; var aIn: AVAssetWriterInput?
    var sessionStartNs: UInt64?              // host ns of the first video frame (or first audio, if no screen)
    var frames = 0, notReady = 0
    var stream: SCStream?
    var display: SCDisplay?; var scale = 1.0; var vw = 0, vh = 0

    // audio
    let engine = AVAudioEngine()
    var aRate = 0.0, aChannels = 0, aFrames: Int64 = 0
    var aFirstNs: UInt64 = 0, aLastNs: UInt64 = 0
    var aIncidents: [AudioIncident] = []
    var aStalled = false, aDead = false
    var watchdog: Timer?

    init(_ o: Options) { opt = o }

    func off(_ ns: UInt64) -> Double { anchor.ms(ns) }
    func nowOff() -> Double { off(nowNs()) }

    // MARK: start
    func start() async throws {
        try FileManager.default.createDirectory(atPath: opt.out, withIntermediateDirectories: true)
        writer = try AVAssetWriter(outputURL: URL(fileURLWithPath: opt.out + "/video.mp4"), fileType: .mp4)
        writer.movieTimeScale = 1000

        if opt.screen {
            let content = try await SCShareableContent.current
            let id = CGMainDisplayID()
            guard let d = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else { throw Err("no display") }
            display = d
            scale = Double(NSScreen.main?.backingScaleFactor ?? 2)
            vw = d.width; vh = d.height          // points: ledger coordinates map 1:1
            let cfg = SCStreamConfiguration()
            cfg.width = vw; cfg.height = vh; cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            cfg.showsCursor = true; cfg.queueDepth = 6
            let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: vw, AVVideoHeightKey: vh,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000]])
            v.expectsMediaDataInRealTime = true; writer.add(v); vIn = v
            if opt.mic { try addAudioInput() }
            guard writer.startWriting() else { throw Err("writer: \(writer.error?.localizedDescription ?? "?")") }
            let s = SCStream(filter: SCContentFilter(display: d, excludingWindows: []), configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "tt.video"))
            stream = s
            try await s.startCapture()
            // Wait for the first frame so no input event precedes the video timeline.
            for _ in 0..<100 { if lock.withLock({ sessionStartNs != nil }) { break }; try await Task.sleep(nanoseconds: 50_000_000) }
            guard lock.withLock({ sessionStartNs != nil }) else { throw Err("no video frame within 5 s") }
        } else {
            if opt.mic { try addAudioInput() }
            guard writer.startWriting() else { throw Err("writer: \(writer.error?.localizedDescription ?? "?")") }
        }
        if opt.mic { try startAudio() }
        guard opt.screen else { watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkAudio() }
            warn("audio-only recording to \(opt.out); no input is recorded"); return }
        try startTap()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, !self.paused, !self.finishing, let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            var e = RawEvent(kind: .focus, t: self.nowOff()); e.chars = app.localizedName ?? app.bundleIdentifier ?? "?"; self.raw.append(e)
        }
        if let app = NSWorkspace.shared.frontmostApplication {   // the app in front at start
            var e = RawEvent(kind: .focus, t: nowOff()); e.chars = app.localizedName ?? "?"; raw.append(e)
        }
        watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkAudio() }
        warn("recording to \(opt.out); stop with Ctrl-C; pause/resume with \(pauseHotkey)")
    }

    // MARK: video
    func stream(_ s: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid, let v = vIn,
              let att = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let st = att[.status] as? Int, st == SCFrameStatus.complete.rawValue else { return }
        let pts = sb.presentationTimeStamp
        lock.lock(); defer { lock.unlock() }
        if sessionStartNs == nil {
            sessionStartNs = UInt64(CMTimeGetSeconds(pts) * 1e9)
            writer.startSession(atSourceTime: pts)
        }
        if paused || finishing { return }
        if v.isReadyForMoreMediaData, writer.status == .writing { v.append(sb); frames += 1 } else { notReady += 1 }
    }
    func stream(_ s: SCStream, didStopWithError error: Error) { lock.withLock { tapIncidents.append("video stream stopped: \(error.localizedDescription)") } }

    // MARK: audio
    func addAudioInput() throws {
        let f = engine.inputNode.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw Err("no audio input device") }
        aRate = f.sampleRate; aChannels = Int(min(f.channelCount, 2))
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: aRate, AVNumberOfChannelsKey: aChannels, AVEncoderBitRateKey: 64_000 * aChannels])
        a.expectsMediaDataInRealTime = true; writer.add(a); aIn = a
    }
    func startAudio() throws {
        let f = engine.inputNode.outputFormat(forBus: 0)
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: f) { [weak self] buf, t in self?.audioBuffer(buf, t) }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in self?.configChanged() }
        try engine.start()
    }
    func audioBuffer(_ buf: AVAudioPCMBuffer, _ t: AVAudioTime) {
        let ns = machToNs(t.hostTime)
        lock.lock(); defer { lock.unlock() }
        if aFirstNs == 0 { aFirstNs = ns }
        aLastNs = ns; aFrames += Int64(buf.frameLength)
        if sessionStartNs == nil, vIn == nil, let sb = makeSampleBuffer(buf, ns) {   // audio-only session: it starts with the first buffer
            sessionStartNs = ns; writer.startSession(atSourceTime: sb.presentationTimeStamp)
        }
        guard let a = aIn, let start = sessionStartNs, ns >= start, !paused, !finishing, !aDead,
              a.isReadyForMoreMediaData, writer.status == .writing, let sb = makeSampleBuffer(buf, ns) else { return }
        a.append(sb)
    }
    func makeSampleBuffer(_ buf: AVAudioPCMBuffer, _ ns: UInt64) -> CMSampleBuffer? {
        var sb: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(aRate)),
                                        presentationTimeStamp: CMTime(value: Int64(ns), timescale: 1_000_000_000), decodeTimeStamp: .invalid)
        guard CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                                   formatDescription: buf.format.formatDescription, sampleCount: CMItemCount(buf.frameLength),
                                   sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sb) == noErr,
              let s = sb,
              CMSampleBufferSetDataBufferFromAudioBufferList(s, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
                                                             flags: 0, bufferList: buf.audioBufferList) == noErr else { return nil }
        return s
    }
    func incident(_ kind: String, _ detail: String) {
        let i = AudioIncident(t_ms: Int(nowOff().rounded()), kind: kind, detail: detail)
        lock.withLock { aIncidents.append(i) }
        warn("audio: \(kind): \(detail)")
    }
    /// AVAudioEngine stops itself when the input device list or format changes (for example AirPods connecting).
    func configChanged() {
        let f = engine.inputNode.outputFormat(forBus: 0)
        incident("config_change", "engine running=\(engine.isRunning) input \(f.sampleRate) Hz \(f.channelCount) ch (recording \(aRate) Hz \(aChannels) ch)")
        guard !finishing else { return }
        if f.sampleRate != aRate || Int(min(f.channelCount, 2)) != aChannels {
            lock.withLock { aDead = true }; incident("format_changed", "input format differs from the AAC track; audio ends here")
            return
        }
        if !engine.isRunning { do { try engine.start(); incident("restarted", "engine restarted after configuration change") } catch { incident("restart_failed", "\(error)") } }
    }
    func checkAudio() {
        guard opt.mic, !paused, !finishing else { return }
        let (last, dead) = lock.withLock { (aLastNs == 0 ? aFirstNs : aLastNs, aDead) }
        guard !dead else { return }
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
            tapIncidents.append("tap disabled (\(type == .tapDisabledByTimeout ? "timeout" : "user input")) at \(Int(nowOff())) ms; events may be missing")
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
        case .leftMouseDown: e.kind = .down; e.clickState = Int(ev.getIntegerValueField(.mouseEventClickState))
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
        lock.lock(); paused.toggle(); let p = paused; lock.unlock()
        if p { pauseStart = t; warn("paused") } else { pauses.append(Pause(start_ms: Int(pauseStart ?? t), end_ms: Int(t))); pauseStart = nil; warn("resumed") }
    }

    // MARK: stop
    func stop() async throws {
        let stopNs = nowNs(); let stopOff = off(stopNs)
        watchdog?.invalidate()
        lock.withLock { finishing = true }
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if opt.mic { engine.stop(); engine.inputNode.removeTap(onBus: 0) }
        try? await stream?.stopCapture()
        if let p = pauseStart { pauses.append(Pause(start_ms: Int(p), end_ms: Int(stopOff))) }
        let startNs = lock.withLock { sessionStartNs } ?? stopNs
        writer.endSession(atSourceTime: CMTime(value: Int64(stopNs), timescale: 1_000_000_000))
        vIn?.markAsFinished(); aIn?.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw Err("writer: \(writer.error?.localizedDescription ?? "status \(writer.status.rawValue)")") }

        let vStart = off(startNs)
        let clock = SessionClock(anchorEpochMs: anchor.epochMs, videoStartMs: vStart)
        let ledger = mergeEvents(raw.sorted { $0.t < $1.t }, clock: clock, redact: opt.redact)
        let w = opt.screen ? vw : 1920, h = opt.screen ? vh : 1080
        try ledgerJSONL(ledger).write(toFile: opt.out + "/ledger.jsonl", atomically: true, encoding: .utf8)
        try makeASS(ledger, width: w, height: h).write(toFile: opt.out + "/overlay.ass", atomically: true, encoding: .utf8)

        let lastOff = aLastNs == 0 ? -1 : Int(off(aLastNs).rounded())
        let span = aLastNs > aFirstNs ? Int(Double(aLastNs - aFirstNs) / 1e6) : 0
        let early = opt.mic && (aDead || aLastNs == 0 || stopOff - off(aLastNs) > 2000 + (Double(pauses.map { $0.end_ms - $0.start_ms }.reduce(0, +)) * 0))
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let m = Manifest(
            session_id: URL(fileURLWithPath: opt.out).lastPathComponent, tool: "telltale 0.1 (M1)", os_version: ProcessInfo.processInfo.operatingSystemVersionString,
            anchor: .init(wall_epoch_ms: anchor.epochMs, wall_iso: iso.string(from: Date(timeIntervalSince1970: Double(anchor.epochMs) / 1000)),
                          clock: "mach_absolute_time offsets from this wall-clock read; no other wall-clock reads"),
            display: .init(id: display?.displayID ?? 0, width_pt: vw, height_pt: vh, scale_factor: scale, origin_x: 0, origin_y: 0),
            video: .init(file: "video.mp4", width: vw, height: vh, start_offset_ms: vStart, duration_ms: Int((stopOff - vStart).rounded()), frames: frames, dropped_writer_not_ready: notReady),
            audio: .init(enabled: opt.mic, codec: "aac", sample_rate: aRate, channels: aChannels, frames_received: aFrames,
                         received_ms: aRate > 0 ? Int(Double(aFrames) / aRate * 1000) : 0, recorded_span_ms: span, last_buffer_offset_ms: lastOff,
                         ended_early: early, incidents: aIncidents),
            pauses: pauses, privacy: .init(redact_text: opt.redact, secure_input_keys_dropped: secureDropped, pause_hotkey: pauseHotkey),
            event_tap_incidents: tapIncidents, ledger_events: ledger.count,
            files: ["video.mp4", "ledger.jsonl", "overlay.ass", "manifest.json"])
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(m).write(to: URL(fileURLWithPath: opt.out + "/manifest.json"))
        warn("done: \(ledger.count) events, \(frames) frames, audio ended_early=\(early), incidents=\(aIncidents.count)")
    }
}

struct Err: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }
