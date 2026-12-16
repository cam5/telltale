// M1 test fixture, not product code. Covers the main display with a black window that flashes white while the
// mouse button is down, then posts a fixed 2-minute script of synthetic input (clicks, double-clicks, drags,
// scrolls, typing, a shortcut, a pause, a stretch under secure input). Synthetic text only.
// The window must cover the screen for as long as the recorder runs, so the session script drives it through files in
// <control-dir>: synth writes `up` once the window shows, starts the script when `go` appears, and exits on `stop`.
// Before `up`, before every press, move, key and scroll, and five times a second, the window must be what is visible
// (`fixtureBlocked`). If not, synth releases a held button and exits 1; the session script then stops the recorder.
// usage: synth <truth.jsonl> <control-dir> [seconds=120]
import AppKit
import Carbon.HIToolbox
import TelltaleCore

let truthPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/dev/null"
let ctl = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : NSTemporaryDirectory()
let total = CommandLine.arguments.count > 3 ? Double(CommandLine.arguments[3])! : 120
func there(_ name: String) -> Bool { FileManager.default.fileExists(atPath: ctl + "/" + name) }
var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
func ns() -> UInt64 { mach_absolute_time() &* UInt64(tb.numer) / UInt64(tb.denom) }
var truth = ""
var downs = 0   // mouse-downs the fixture itself saw (local plus global), reported to stderr at exit

final class Flash: NSView {
    var white = false { didSet { layer?.backgroundColor = (white ? NSColor.white : NSColor.black).cgColor } }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // the app may not be active: do not swallow the click
    override func mouseDown(with e: NSEvent) { white = true; downs += 1 }
    override func mouseUp(with e: NSEvent) { white = false }
    override func keyDown(with e: NSEvent) {}
    override func performKeyEquivalent(with e: NSEvent) -> Bool { true }
}
final class Win: NSWindow { override var canBecomeKey: Bool { true } }

let app = NSApplication.shared; app.setActivationPolicy(.accessory)
let scr = NSScreen.screens[0].frame   // the primary display, the one the recorder records (`main` is the one with focus)
let win = Win(contentRect: scr, styleMask: .borderless, backing: .buffered, defer: false)
let view = Flash(frame: scr); view.wantsLayer = true; view.white = false
win.contentView = view; win.level = .screenSaver; win.backgroundColor = .black
// Show on whichever Space is visible, including over a full-screen app.
win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
win.makeKeyAndOrderFront(nil); win.makeFirstResponder(view); app.activate(ignoringOtherApps: true)

// Another app can take focus during a run (it did in the first test), and an inactive window gets no mouse events:
// a global monitor (sees events sent to other apps) flips the flash too.
NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { e in view.white = e.type == .leftMouseDown; if e.type == .leftMouseDown { downs += 1 } }
let H = scr.height   // CG coordinates: origin top-left, points
/// Main thread only. `p` is in CG coordinates.
func blocked(at p: CGPoint) -> String? {
    fixtureBlocked(active: app.isActive, onActiveSpace: win.isOnActiveSpace,
                   topWindow: NSWindow.windowNumber(at: NSPoint(x: p.x, y: H - p.y), belowWindowWithWindowNumber: 0),
                   ownWindow: win.windowNumber)
}
let centre = CGPoint(x: scr.width / 2, y: H / 2)
var held: CGPoint?   // where the left button is down
func abort(_ why: String) -> Never {
    if let p = held { CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap) }
    FileHandle.standardError.write("synth: stopped, \(why)\n".data(using: .utf8)!); exit(1)
}
func post(_ e: CGEvent?, _ what: String, _ x: Double = 0, _ y: Double = 0) {
    guard let e else { return }
    // Releases always go through, so nothing stays held down.
    if e.type != .leftMouseUp && e.type != .keyUp {
        let pointer = e.type == .leftMouseDown || e.type == .leftMouseDragged
        if let why = DispatchQueue.main.sync(execute: { blocked(at: pointer ? e.location : centre) }) { abort(why) }
    }
    if e.type == .leftMouseDown || e.type == .leftMouseDragged { held = e.location }
    if e.type == .leftMouseUp { held = nil }
    truth += "{\"mach_ns\":\(ns()),\"what\":\"\(what)\",\"x\":\(Int(x)),\"y\":\(Int(y))}\n"
    e.post(tap: .cghidEventTap)
}
func mouse(_ t: CGEventType, _ x: Double, _ y: Double, state: Int64 = 1) {
    let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)
    e?.setIntegerValueField(.mouseEventClickState, value: state)
    post(e, "\(t.rawValue)", x, y)
}
func click(_ x: Double, _ y: Double, state: Int64 = 1) { mouse(.leftMouseDown, x, y, state: state); usleep(60_000); mouse(.leftMouseUp, x, y, state: state) }
func drag(_ x: Double, _ y: Double, _ x2: Double, _ y2: Double) {
    mouse(.leftMouseDown, x, y); usleep(60_000)
    for i in 1...10 { mouse(.leftMouseDragged, x + (x2 - x) * Double(i) / 10, y + (y2 - y) * Double(i) / 10); usleep(30_000) }
    mouse(.leftMouseUp, x2, y2)
}
func scroll(_ dy: Int32) { for _ in 0..<5 { post(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0), "scroll"); usleep(40_000) } }
func type(_ s: String) {
    for ch in s.utf16 {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
            e?.flags = []; var c = ch; e?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c); post(e, down ? "keydown" : "keyup")
        }
        usleep(70_000)
    }
}
func chord(_ key: Int, _ flags: CGEventFlags) {
    for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down); e?.flags = down ? flags : []; post(e, "chord") }
}

// (seconds from start, action). Click positions are fixed so runs are repeatable.
let W = Double(scr.width)
var script: [(Double, () -> Void)] = []
for i in 0..<14 { let t = 4.0 + Double(i) * 6; let x = 150 + Double((i * 211) % Int(W - 300)), y = 150 + Double((i * 137) % Int(Double(H) - 300))
    script.append((t, { click(x, y) })) }
script += [
    (22.5, { click(400, 400); usleep(120_000); click(400, 400, state: 2) }),
    (34.5, { drag(300, 300, 800, 500) }),
    (40.5, { scroll(-12) }),
    (46.5, { type("hello telltale") }),
    (52.5, { chord(40, [.maskCommand, .maskShift]) }),
    (58.5, { click(600, 300); usleep(120_000); click(600, 300, state: 2) }),
    (70.5, { drag(900, 200, 400, 600) }),
    (76.5, { scroll(8) }),
    (82.5, { EnableSecureEventInput() }),
    (83.5, { type("secret") }),
    (86.5, { DisableSecureEventInput() }),
    (92.5, { chord(35, [.maskControl, .maskAlternate, .maskCommand]) }),   // pause hotkey
    (94.5, { click(500, 500); type("unseen") }),                          // must not appear in the ledger
    (98.5, { chord(35, [.maskControl, .maskAlternate, .maskCommand]) }),   // resume
    (104.5, { click(700, 400) }),
    (110.5, { click(250, 650) }),
]
// A serial background queue: the click helpers sleep between down and up, and on the main thread that blocked the
// window from drawing the flash (it showed for 3 of 18 clicks).
let q = DispatchQueue(label: "synth.script")
var timers: [DispatchSourceTimer] = []
func finish() {
    try? truth.write(toFile: truthPath, atomically: true, encoding: .utf8)
    FileHandle.standardError.write("synth: \(downs) mouse-downs seen\n".data(using: .utf8)!); exit(0)
}
func start() {
    let t0 = ns()
    for (t, f) in script where t < total - 2 {
        timers.append(exactTimer(after: t, queue: q) {
            FileHandle.standardError.write(String(format: "synth: step scheduled %.3f s, fired %.3f s\n", t, Double(ns() - t0) / 1e9).data(using: .utf8)!)
            f()
        })
    }
}
var started = false
let began = ns()
let poll = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
    if there("up"), !there("stop"), let why = blocked(at: centre) { abort(why) }
    if !started && there("go") { started = true; start() }
    if there("stop") || Double(ns() - began) / 1e9 > total + 120 { finish() }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    if let why = blocked(at: centre) { abort(why) }   // no `up`, so nothing is recorded
    FileManager.default.createFile(atPath: ctl + "/up", contents: nil)
}
app.run()
