import Testing
import Foundation
@testable import TelltaleCore

/// Attributes and child elements by name; remembers every attribute asked of it.
final class Fake: AXNode {
    let strings: [String: String], nodes: [String: Fake]
    var asked: [String] = []
    init(_ strings: [String: String], _ nodes: [String: Fake] = [:]) { self.strings = strings; self.nodes = nodes }
    func string(_ a: String) -> String? { asked.append(a); return strings[a] }
    func node(_ a: String) -> AXNode? { asked.append(a); return nodes[a] }
}

@Test func targetHasRoleTitleAppAndWindow() {
    let e = Fake(["AXRole": "AXButton", "AXTitle": "Save"], ["AXWindow": Fake(["AXTitle": "Untitled"])])
    #expect(readTarget(e, app: "TextEdit", redact: false) == Target(role: "AXButton", title: "Save", app: "TextEdit", window: "Untitled"))
}

@Test func titleFallsBackThroughDescriptionLabelAndKind() {
    let w = ["AXWindow": Fake([:])]
    #expect(readTarget(Fake(["AXRole": "AXButton", "AXTitle": "  ", "AXDescription": "7"], w), app: nil, redact: false)?.title == "7")
    let label = Fake(["AXRole": "AXStaticText", "AXValue": "Name:"])
    #expect(readTarget(Fake(["AXRole": "AXTextField"], ["AXTitleUIElement": label]), app: nil, redact: false)?.title == "Name:")
    #expect(readTarget(Fake(["AXRole": "AXButton", "AXRoleDescription": "close button"]), app: nil, redact: false)?.title == "close button")
}

@Test func secureFieldValueIsNeverAsked() {
    let e = Fake(["AXRole": "AXTextField", "AXSubrole": "AXSecureTextField", "AXValue": "hunter2", "AXRoleDescription": "secure text field"])
    let t = readTarget(e, app: "x", redact: false)
    #expect(t?.role == "AXSecureTextField" && t?.title == "secure text field")
    #expect(!e.asked.contains("AXValue"))
}

@Test func fieldValuesAreNeverAskedAndStaticTextOnlyWithoutRedaction() {
    for role in ["AXTextField", "AXTextArea", "AXComboBox", "AXCell"] {
        let e = Fake(["AXRole": role, "AXValue": "private"])
        #expect(readTarget(e, app: nil, redact: false)?.title == nil && !e.asked.contains("AXValue"))
    }
    let text = Fake(["AXRole": "AXStaticText", "AXValue": "Wi-Fi", "AXRoleDescription": "text"])
    #expect(readTarget(text, app: nil, redact: false)?.title == "Wi-Fi")
    let redacted = Fake(["AXRole": "AXStaticText", "AXValue": "Wi-Fi", "AXRoleDescription": "text"])
    #expect(readTarget(redacted, app: nil, redact: true)?.title == "text" && !redacted.asked.contains("AXValue"))
}

@Test func stoppedReadKeepsWhatItHas() {
    let e = Fake(["AXRole": "AXButton", "AXTitle": "Save"])
    var calls = 0
    let t = readTarget(e, app: "A", redact: false) { calls += 1; return calls > 1 }
    #expect(t == Target(role: "AXButton", app: "A") && e.asked == ["AXRole"])
}

@Test func longTextIsCut() {
    let e = Fake(["AXRole": "AXStaticText", "AXValue": String(repeating: "a", count: 5000)])
    #expect(readTarget(e, app: nil, redact: false)?.title?.count == targetTextLimit)
}

@Test func clickDoubleClickAndDragCarryThePressTarget() {
    let a = Target(role: "AXButton", title: "A"), b = Target(role: "AXButton", title: "B")
    func down(_ t: Double, _ target: Target?, state: Int = 1) -> RawEvent { var e = ev(.down, t, state: state); e.target = target; return e }
    let l = merged([down(0, a), ev(.up, 10), down(100, b, state: 2), ev(.up, 110, state: 2),
                    down(3000, b), ev(.drag, 3010, x: 50), ev(.up, 3020, x: 50)])
    #expect(l.map(\.type) == ["mouse.doubleclick", "mouse.drag"])
    #expect(l.map(\.target) == [a, b])
}

@Test func targetIsAnObjectWithExplicitNullsAndReadsBack() throws {
    var d = ev(.down, 0); d.target = Target(role: "AXMenuBarItem", title: "View", app: "Calculator")
    let l = merged([d, ev(.up, 10)])
    let line = try ledgerJSONL(l)
    #expect(line.contains(#""target":{"app":"Calculator","role":"AXMenuBarItem","title":"View","window":null}"#))
    #expect(try JSONDecoder().decode(LedgerEvent.self, from: Data(line.utf8)) == l[0])
}

@Test func readReturnsAtOnceWhileAnAppHangs() {
    let release = DispatchSemaphore(value: 0)
    let r = TargetReader { x, _, _ in
        if x == 0 { release.wait() }
        return Target(role: "AXButton", title: "\(Int(x))")
    }
    let began = DispatchTime.now().uptimeNanoseconds
    r.read(id: 0, x: 0, y: 0, eventNs: began)
    r.read(id: 1, x: 1, y: 0, eventNs: began)
    #expect(DispatchTime.now().uptimeNanoseconds - began < 100_000_000)
    let out = r.finish(timeoutMs: 300)          // the second read is not held up by the first
    #expect(out.targets == [1: Target(role: "AXButton", title: "1")] && out.unanswered == 1)
    release.signal()
}

@Test func budgetAndPauseStopARead() {
    let r = TargetReader(budgetMs: 20) { _, _, stop in Thread.sleep(forTimeInterval: 0.05); return stop() ? Target(role: "over") : Target(role: "under") }
    r.read(id: 0, x: 0, y: 0, eventNs: DispatchTime.now().uptimeNanoseconds)
    #expect(r.finish().targets[0]?.role == "over")
    let p = TargetReader { _, _, _ in Target(role: "read") }
    p.setPaused(true)
    p.read(id: 0, x: 0, y: 0, eventNs: DispatchTime.now().uptimeNanoseconds)
    #expect(p.finish().targets.isEmpty)
}
