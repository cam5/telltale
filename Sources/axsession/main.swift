// Test fixture, not product code. Drives Calculator with synthetic input so a recording can be checked for targets:
// clicks on its keys, a double-click, drags from one key to another, a drag of its window and back, its View menu, and
// one click while the recorder is paused. Before each press it reads the element from Calculator itself and writes it
// to <truth.jsonl>; scripts/target-check.py compares that with the ledger.
// It covers the main display with a black window behind Calculator, so the recording shows little else (the menu bar
// stays). It refuses to start if Calculator is already open, and stops before any press that would not reach
// Calculator. Driven through files like synth: writes `up`, starts on `go`, writes `done`, quits on `stop`.
// usage: axsession <truth.jsonl> <control-dir>
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import TelltaleCore

guard CommandLine.arguments.count == 3 else { print("usage: axsession <truth.jsonl> <control-dir>"); exit(2) }
let truthPath = CommandLine.arguments[1], ctl = CommandLine.arguments[2]
let calcID = "com.apple.calculator"
func there(_ name: String) -> Bool { FileManager.default.fileExists(atPath: ctl + "/" + name) }
func say(_ s: String) { FileHandle.standardError.write("axsession: \(s)\n".data(using: .utf8)!) }
var calc: NSRunningApplication?
var held: CGPoint?
func abort(_ why: String) -> Never {
    if let p = held { CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap) }
    say("stopped, \(why)"); calc?.terminate(); exit(1)
}
guard AXIsProcessTrusted() else { abort("Accessibility is not granted to this terminal") }
guard NSRunningApplication.runningApplications(withBundleIdentifier: calcID).isEmpty else { abort("Calculator is already open; quit it first") }

let nsApp = NSApplication.shared; nsApp.setActivationPolicy(.accessory)
let screen = NSScreen.screens[0].frame
let backdrop = NSWindow(contentRect: screen, styleMask: .borderless, backing: .buffered, defer: false)
backdrop.backgroundColor = .black; backdrop.collectionBehavior = [.canJoinAllSpaces]
backdrop.makeKeyAndOrderFront(nil); nsApp.activate(ignoringOtherApps: true)

let system = AXUIElementCreateSystemWide()
AXUIElementSetMessagingTimeout(system, axCallTimeoutSeconds)
@Sendable func value(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func kids(_ e: AXUIElement, _ a: String = "AXChildren") -> [AXUIElement] { value(e, a) as? [AXUIElement] ?? [] }
func str(_ e: AXUIElement, _ a: String) -> String { value(e, a) as? String ?? "" }
func frame(_ e: AXUIElement) -> CGRect? {
    guard let v = value(e, "AXFrame"), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var r = CGRect.zero; return AXValueGetValue(v as! AXValue, .cgRect, &r) ? r : nil
}
@Sendable func centre(_ e: AXUIElement) -> CGPoint { guard let f = frame(e) else { abort("an element lost its frame") }; return CGPoint(x: f.midX.rounded(), y: f.midY.rounded()) }
func descendants(_ e: AXUIElement, depth: Int = 0) -> [AXUIElement] { depth > 8 ? [] : kids(e).flatMap { [$0] + descendants($0, depth: depth + 1) } }

/// Nothing is posted unless Calculator is in front and is what the pointer would hit.
@Sendable func guardPress(_ p: CGPoint) {
    guard DispatchQueue.main.sync(execute: { NSWorkspace.shared.frontmostApplication?.processIdentifier }) == calc!.processIdentifier
    else { abort("Calculator is not in front") }
    var el: AXUIElement?, pid: pid_t = 0
    guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &el) == .success, let el,
          AXUIElementGetPid(el, &pid) == .success, pid == calc!.processIdentifier else { abort("something else is at the next point") }
}
@Sendable func mouse(_ t: CGEventType, _ p: CGPoint, state: Int64 = 1) {
    let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
    e?.setIntegerValueField(.mouseEventClickState, value: state)
    if t == .leftMouseDown { held = p }
    if t == .leftMouseUp { held = nil }
    e?.post(tap: .cghidEventTap)
}
var truth: [String] = []
@Sendable func expect(_ type: String, _ p: CGPoint, _ e: AXUIElement) {
    let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
    let t = axTarget(AXElement(e), redact: false).flatMap { try? enc.encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "null"
    truth.append("{\"type\":\"\(type)\",\"x\":\(Int(p.x)),\"y\":\(Int(p.y)),\"target\":\(t)}")
}
@Sendable func click(_ e: AXUIElement, note: Bool = true) {
    let p = centre(e); guardPress(p)
    if note { expect("mouse.click", p, e) }
    mouse(.leftMouseDown, p); usleep(80_000); mouse(.leftMouseUp, p); usleep(900_000)
}
@Sendable func drag(from p: CGPoint, to q: CGPoint, _ e: AXUIElement) {
    guardPress(p); expect("mouse.drag", p, e)
    mouse(.leftMouseDown, p); usleep(80_000)
    for i in 1...10 { mouse(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * Double(i) / 10, y: p.y + (q.y - p.y) * Double(i) / 10)); usleep(30_000) }
    mouse(.leftMouseUp, q); usleep(900_000)
}
@Sendable func chord(_ key: Int, _ flags: CGEventFlags) {
    for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down); e?.flags = down ? flags : []; e?.post(tap: .cghidEventTap) }
    usleep(900_000)
}

var window: AXUIElement!, keys: [AXUIElement] = []
func run() {
    let app = AXUIElementCreateApplication(calc!.processIdentifier)
    guard let top = frame(window)?.minY else { abort("no Calculator window") }
    for i in 0..<min(keys.count, 16) { click(keys[i]) }
    click(keys[0]); click(keys[0])      // the top-left key (clear or delete): its own click can rename it
    do {
        let p = centre(keys[1]); guardPress(p); expect("mouse.doubleclick", p, keys[1])
        for state: Int64 in [1, 2] { mouse(.leftMouseDown, p, state: state); usleep(60_000); mouse(.leftMouseUp, p, state: state); usleep(80_000) }
        usleep(900_000)
    }
    for (a, b) in [(4, 7), (8, 5), (9, 10)] where max(a, b) < keys.count { drag(from: centre(keys[a]), to: centre(keys[b]), keys[a]) }
    // The window by its title bar, and back. The element is whatever is there before the press.
    for dx in [120.0, -120.0] {
        guard let f = frame(window) else { abort("no Calculator window") }
        let p = CGPoint(x: (f.minX + f.width * 0.6).rounded(), y: (top + 14).rounded())
        var el: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &el) == .success, let el else { abort("nothing on the title bar") }
        drag(from: p, to: CGPoint(x: p.x + dx, y: p.y), el)
    }
    // A menu opens on the press itself. Choose the item that is already ticked, which changes nothing.
    let bar = value(app, "AXMenuBar").map { kids($0 as! AXUIElement) } ?? []
    if let view = bar.first(where: { str($0, "AXTitle") == "View" }) {
        click(view)
        if let ticked = kids(view).flatMap({ kids($0) }).first(where: { !str($0, "AXMenuItemMarkChar").isEmpty }) { click(ticked) }
        else { abort("no ticked item in the View menu") }
    } else { say("no View menu; the menu clicks are skipped") }
    chord(kVK_ANSI_P, [.maskControl, .maskAlternate, .maskCommand])
    click(keys[2], note: false)         // paused: must not be in the ledger
    chord(kVK_ANSI_P, [.maskControl, .maskAlternate, .maskCommand])
    click(keys[3])
    try? (truth.joined(separator: "\n") + "\n").write(toFile: truthPath, atomically: true, encoding: .utf8)
    FileManager.default.createFile(atPath: ctl + "/done", contents: nil)
}

let began = Date()
var started = false
let config = NSWorkspace.OpenConfiguration(); config.activates = true
guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: calcID) else { abort("Calculator not found") }
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    NSWorkspace.shared.openApplication(at: url, configuration: config) { a, e in DispatchQueue.main.async { calc = a; if a == nil { abort("Calculator did not open: \(e?.localizedDescription ?? "?")") } } }
}
let poll = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
    if there("stop") { calc?.terminate(); exit(0) }
    if Date().timeIntervalSince(began) > 180 { abort("timed out") }
    if !there("up"), let pid = calc?.processIdentifier, Date().timeIntervalSince(began) > 3 {
        guard let w = kids(AXUIElementCreateApplication(pid), "AXWindows").first, let f = frame(w) else { return }
        window = w
        // The keypad: buttons below the title bar, in reading order. Never the window's own buttons.
        keys = descendants(w).filter {
            str($0, "AXRole") == "AXButton" && !["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"].contains(str($0, "AXSubrole"))
                && (frame($0).map { $0.minY > f.minY + 60 && $0.width >= 30 && $0.height >= 30 } ?? false)
        }.sorted { let a = frame($0)!, b = frame($1)!; return abs(a.minY - b.minY) > 5 ? a.minY < b.minY : a.minX < b.minX }
        guard keys.count >= 11 else { return }
        say("Calculator open, \(keys.count) keys")
        FileManager.default.createFile(atPath: ctl + "/up", contents: nil)
    }
    if !started && there("go") { started = true; DispatchQueue(label: "axsession.script").async { run() } }
}
nsApp.run()
