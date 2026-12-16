// Test fixture, not product code: times the recorder's accessibility reads against a window of its own that is fully
// transparent, ordered behind everything, takes no clicks and is never activated. Posts no input, records nothing and
// asks no other app. Synthetic text only. Needs Accessibility for the terminal.
// The hit test is not measured here: macOS answers it "not implemented" for this window (also tried in front at 1%
// opacity), so elements are found through the app's window list. The recorder's log gives read times with hit tests.
// usage: axprobe [rounds=200]
import AppKit
import ApplicationServices
import TelltaleCore

let args = Array(CommandLine.arguments.dropFirst())

if args.first == "host" {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    let win = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
    win.title = "probe window"
    win.alphaValue = 0; win.ignoresMouseEvents = true
    let views: [NSView] = [NSButton(title: "Probe button", target: nil, action: nil), NSTextField(labelWithString: "Probe label"),
                           NSTextField(string: "field value that must not be read"), NSSecureTextField(string: "secret that must not be read")]
    for (i, v) in views.enumerated() { v.frame = NSRect(x: 20, y: 240 - i * 60, width: 300, height: 30); win.contentView!.addSubview(v) }
    win.orderBack(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { print("ready"); fflush(stdout) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 120) { exit(0) }   // never outlive a killed parent by long
    app.run()
}

guard AXIsProcessTrusted() else { print("Accessibility is not granted to this terminal"); exit(1) }
let rounds = args.first.flatMap { Int($0) } ?? 200
let host = Process(); let pipe = Pipe()
host.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); host.arguments = ["host"]; host.standardOutput = pipe
try host.run()
defer { kill(host.processIdentifier, SIGCONT); host.terminate() }
_ = pipe.fileHandleForReading.availableData

AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), axCallTimeoutSeconds)     // holds for the whole process
let app = AXUIElementCreateApplication(host.processIdentifier)
func elements(_ e: AXUIElement, _ attribute: String) -> [AXUIElement] {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, attribute as CFString, &v) == .success ? (v as? [AXUIElement]) ?? [] : []
}
func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func ms(since: UInt64) -> Double { Double(now() - since) / 1e6 }
func json(_ t: Target?) -> String { t.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "null" }

let found = elements(app, "AXWindows").flatMap { elements($0, "AXChildren") }.map { AXElement($0) }
guard !found.isEmpty else { print("no elements in the probe window"); exit(1) }
var read: [Double] = []
for e in found {
    var times: [Double] = [], last: Target?
    for _ in 0..<rounds { let t0 = now(); last = axTarget(e, redact: false); times.append(ms(since: t0)) }
    read += times
    let s = times.sorted()
    print(String(format: "median %.2f, p95 %.2f, max %.2f ms over %d reads:", s[s.count / 2], s[s.count * 95 / 100], s[s.count - 1], rounds))
    print("  \(json(last))")
}

// An app that stops answering: stop the host, then read through the recorder's TargetReader.
kill(host.processIdentifier, SIGSTOP)
nonisolated(unsafe) let button = found[0], root = app
let cases: [(String, TargetReader.Lookup)] = [
    ("hit test on a hung app", { _, _, stop in axElement(atX: 270, y: 725, under: root).flatMap { axTarget($0, redact: false, stop: stop) } }),
    ("app hung after its hit test", { _, _, stop in axTarget(button, redact: false, stop: stop) }),
]
for (name, lookup) in cases {
    for n in 1...3 {
        let reader = TargetReader(lookup: lookup)
        let t0 = now()
        reader.read(id: 0, x: 0, y: 0, eventNs: t0)
        let queued = ms(since: t0)
        let r = reader.finish(timeoutMs: 5000)
        print(String(format: "%@ %d: read() returned in %.3f ms; lookup ended after %.0f ms, unanswered %d, target ",
                     name, n, queued, r.timings.first?.readMs ?? -1, r.unanswered) + json(r.targets[0]))
    }
}
kill(host.processIdentifier, SIGCONT)
usleep(200_000)
let t0 = now()
let back = axTarget(button, redact: false)
print(String(format: "after it answers again, %.1f ms: ", ms(since: t0)) + json(back))
