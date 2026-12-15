// THROWAWAY M0 probe (TEL-2). Synthetic input and tone/silence audio only. Not product code.
// build: swiftc -O -swift-version 5 probe.swift -o $OUT/probe
// usage: probe post <out.jsonl> <count> | listen <out.jsonl> <seconds> | audio <out.json> <seconds> | video <out.json> <seconds>
import Foundation
import CoreGraphics
import AVFoundation
import ScreenCaptureKit
import CoreMedia

var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
func machNs() -> UInt64 { mach_absolute_time() &* UInt64(tb.numer) / UInt64(tb.denom) }
func wallMs() -> Double { Date().timeIntervalSince1970 * 1000 }
func line(_ d: [String: Any]) -> String { String(data: try! JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]), encoding: .utf8)! + "\n" }

let a = CommandLine.arguments
guard a.count >= 4 else { print("usage: probe post|listen|audio|video <out> <n>"); exit(2) }
let out = a[2]; let n = Double(a[3])!
var buf = ""

switch a[1] {
case "post":
  // Mouse-move events at unique coordinates; log mach ns and wall ms read immediately before CGEventPost.
  srand48(7)
  for i in 0..<Int(n) {
    let p = CGPoint(x: 200 + (i % 800), y: 300 + (i / 800))
    let ev = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)!
    let m = machNs(), w = wallMs()
    ev.post(tap: .cghidEventTap)
    buf += line(["i": i, "x": p.x, "y": p.y, "mach_ns": m, "wall_ms": w])
    usleep(UInt32(50_000 + drand48() * 150_000))
  }
case "listen":
  // Listen-only tap, logs CGEvent timestamp and callback-time mach clock per mouse move.
  var rows: [[String: Any]] = []
  let cb: CGEventTapCallBack = { _, _, ev, ref in
    let r = ref!.assumingMemoryBound(to: [[String: Any]].self)
    r.pointee.append(["x": ev.location.x, "y": ev.location.y, "ev_ns": ev.timestamp, "cb_ns": machNs(), "cb_wall_ms": wallMs()])
    return Unmanaged.passUnretained(ev)
  }
  withUnsafeMutablePointer(to: &rows) { ptr in
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                      eventsOfInterest: CGEventMask(1 << CGEventType.mouseMoved.rawValue), callback: cb, userInfo: ptr) else {
      print("tapCreate failed: Input Monitoring/Accessibility missing"); exit(3) }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    CFRunLoopRunInMode(.defaultMode, n, false)
  }
  for r in rows { buf += line(r) }
case "audio":
  // AVAudioEngine input tap; compare samples/rate with mach-clock elapsed, and with the hardware host time of the buffers.
  let eng = AVAudioEngine(); let inp = eng.inputNode; let fmt = inp.outputFormat(forBus: 0)
  var frames: Int64 = 0; var firstHost: UInt64 = 0; var lastHost: UInt64 = 0; var lastCount: Int64 = 0
  inp.installTap(onBus: 0, bufferSize: 4096, format: fmt) { b, t in
    if firstHost == 0 { firstHost = t.hostTime }
    lastHost = t.hostTime; lastCount = Int64(b.frameLength); frames += Int64(b.frameLength)
  }
  NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: eng, queue: nil) { _ in
    FileHandle.standardError.write("config change at frames=\(frames) running=\(eng.isRunning)\n".data(using: .utf8)!) }
  let t0 = machNs(); try! eng.start()
  CFRunLoopRunInMode(.defaultMode, n, false)
  let t1 = machNs(); eng.stop()
  let elapsed = Double(t1 - t0) / 1e9
  let hostSpan = Double((lastHost &- firstHost) &* UInt64(tb.numer) / UInt64(tb.denom)) / 1e9
  // samples covered by buffers up to (not including) the last one, vs host-time span between first and last buffer starts
  let samplesToLast = Double(frames - lastCount) / fmt.sampleRate
  buf = line(["rate": fmt.sampleRate, "frames": frames, "elapsed_s": elapsed, "samples_s": Double(frames) / fmt.sampleRate,
              "drift_ms_vs_elapsed": (Double(frames) / fmt.sampleRate - elapsed) * 1000,
              "drift_ms_samples_vs_hosttime": (samplesToLast - hostSpan) * 1000])
case "video":
  // SCStream at 30 fps; per frame, PTS minus mach clock at receipt, and PTS span vs mach span.
  final class Out: NSObject, SCStreamOutput {
    var pts: [Double] = []; var rx: [Double] = []
    func stream(_ s: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of t: SCStreamOutputType) {
      guard t == .screen, sb.isValid,
            let att = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
            let st = att[.status] as? Int, st == SCFrameStatus.complete.rawValue else { return }
      pts.append(CMTimeGetSeconds(sb.presentationTimeStamp)); rx.append(Double(machNs()) / 1e9)
    }
  }
  let sem = DispatchSemaphore(value: 0); let o = Out()
  Task {
    let c = try await SCShareableContent.current; let d = c.displays[0]
    let cfg = SCStreamConfiguration(); cfg.width = 1280; cfg.height = 800; cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    let s = SCStream(filter: SCContentFilter(display: d, excludingWindows: []), configuration: cfg, delegate: nil)
    try s.addStreamOutput(o, type: .screen, sampleHandlerQueue: DispatchQueue(label: "v"))
    try await s.startCapture(); try await Task.sleep(nanoseconds: UInt64(n * 1e9)); try await s.stopCapture(); sem.signal()
  }
  CFRunLoopRunInMode(.defaultMode, 0.01, false); sem.wait()
  let lat = zip(o.rx, o.pts).map { ($0 - $1) * 1000 }
  let ptsSpan = (o.pts.last ?? 0) - (o.pts.first ?? 0), rxSpan = (o.rx.last ?? 0) - (o.rx.first ?? 0)
  buf = line(["frames": o.pts.count, "pts_span_s": ptsSpan, "mach_span_s": rxSpan, "drift_ms": (ptsSpan - rxSpan) * 1000,
              "latency_ms_min": lat.min() ?? 0, "latency_ms_max": lat.max() ?? 0])
default: exit(2)
}
try! buf.write(toFile: out, atomically: true, encoding: .utf8)
