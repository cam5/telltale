import Testing
import Foundation
@testable import TelltaleCore

let clock = SessionClock(anchorEpochMs: 1_800_000_000_000, videoStartMs: 100)

func ev(_ k: RawEvent.Kind, _ t: Double, x: Double = 0, y: Double = 0, state: Int = 1, code: Int = -1, chars: String = "", mods: Mods = [], dx: Double = 0, dy: Double = 0) -> RawEvent {
    var e = RawEvent(kind: k, t: t); e.x = x; e.y = y; e.clickState = state; e.keyCode = code; e.chars = chars; e.mods = mods; e.dx = dx; e.dy = dy; return e
}
func merged(_ r: [RawEvent], redact: Bool = false) -> [LedgerEvent] { mergeEvents(r, clock: clock, redact: redact) }

@Test func clickUsesAnchorPlusOffsetAndVideoStart() {
    let l = merged([ev(.down, 1000, x: 10.4, y: 20.6), ev(.up, 1060, x: 10, y: 20)])
    #expect(l.count == 1)
    #expect(l[0].type == "mouse.click" && l[0].pos == Point(x: 10, y: 21))
    #expect(l[0].t_epoch_ms == 1_800_000_001_000 && l[0].t_video_ms == 900)
}

@Test func doubleClickReplacesPair() {
    let l = merged([ev(.down, 1000, x: 5, y: 5), ev(.up, 1050, x: 5, y: 5), ev(.down, 1200, x: 5, y: 5, state: 2), ev(.up, 1250, x: 5, y: 5, state: 2)])
    #expect(l.map(\.type) == ["mouse.doubleclick"])
    #expect(l[0].t_video_ms == 900)
}

@Test func dragKeepsEndpointsNotPath() {
    let l = merged([ev(.down, 0, x: 0, y: 0), ev(.drag, 50, x: 30, y: 0), ev(.drag, 100, x: 60, y: 40), ev(.up, 150, x: 100, y: 50)])
    #expect(l.count == 1 && l[0].type == "mouse.drag")
    #expect(l[0].pos == Point(x: 0, y: 0) && l[0].pos_end == Point(x: 100, y: 50) && l[0].duration_ms == 150)
}

@Test func smallWobbleIsAClick() {
    let l = merged([ev(.down, 0, x: 0, y: 0), ev(.drag, 20, x: 3, y: 2), ev(.up, 40, x: 3, y: 2)])
    #expect(l.map(\.type) == ["mouse.click"])
}

@Test func scrollBurstsMerge() {
    let l = merged([ev(.scroll, 0, x: 9, y: 9, dy: -3), ev(.scroll, 100, dy: -4), ev(.scroll, 1000, dy: 5)])
    #expect(l.count == 2 && l[0].scroll_dy == -7 && l[1].scroll_dy == 5)
}

@Test func typingBecomesOneRunWithBackspace() {
    let k = [ev(.key, 0, code: 4, chars: "h"), ev(.key, 100, code: 34, chars: "i"), ev(.key, 200, code: 0, chars: "x"),
             ev(.key, 300, code: 51), ev(.key, 400, code: 49, chars: " "), ev(.key, 500, code: 13, chars: "w")]
    let l = merged(k)
    #expect(l.count == 1 && l[0].type == "key.type" && l[0].text == "hi w" && l[0].duration_ms == 500)
}

@Test func redactionHidesTypedTextOnly() {
    let k = [ev(.key, 0, code: 4, chars: "s"), ev(.key, 50, code: 8, chars: "c", mods: .cmd)]
    let l = merged(k, redact: true)
    #expect(l.map(\.type) == ["key.type", "key.shortcut"])
    #expect(l[0].text == "[redacted]" && l[1].text == "cmd+c")
}

@Test func shortcutsAndSpecialKeysBreakRuns() {
    let l = merged([ev(.key, 0, code: 4, chars: "a"), ev(.key, 50, code: 36, chars: "\r"), ev(.key, 100, code: 4, chars: "b", mods: [.cmd, .shift])])
    #expect(l.map(\.type) == ["key.type", "key.shortcut", "key.shortcut"])
    #expect(l[1].text == "return" && l[2].text == "shift+cmd+b")
}

@Test func typingGapStartsNewRun() {
    let l = merged([ev(.key, 0, code: 4, chars: "a"), ev(.key, 3000, code: 4, chars: "b")])
    #expect(l.map(\.text) == ["a", "b"])
}

@Test func focusEvent() {
    let l = merged([ev(.focus, 500, chars: "Notes")])
    #expect(l[0].type == "app.focus" && l[0].text == "Notes" && l[0].pos == nil)
}

@Test func ledgerLineHasBriefFieldsAndNullTarget() throws {
    let s = try ledgerJSONL(merged([ev(.focus, 500, chars: "Notes")]))
    let o = try JSONSerialization.jsonObject(with: Data(s.utf8)) as! [String: Any]
    for k in ["t_epoch_ms", "t_video_ms", "type", "pos", "target", "text", "source"] { #expect(o[k] != nil, "missing \(k)") }
    #expect(o["target"] is NSNull && o["pos"] is NSNull && o["source"] as? String == "os")
}

@Test func overlayIsGeneratedFromLedger() {
    let l = merged([ev(.down, 1100, x: 100, y: 200), ev(.up, 1150, x: 100, y: 200), ev(.key, 2000, code: 4, chars: "{a}")])
    let a = makeASS(l, width: 1470, height: 956)
    #expect(a.contains("PlayResX: 1470"))
    #expect(a.contains("Dialogue: 0,0:00:01.00,0:00:01.40,Shape"))   // click at t_video 1000 ms, shown 400 ms
    #expect(a.contains("\\{a\\}"))
    #expect(assTime(61_234) == "0:01:01.23")
}
