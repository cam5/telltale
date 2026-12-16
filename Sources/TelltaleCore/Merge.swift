import Foundation

public let dragThresholdPx = 10.0
public let typeGapMs = 2000.0
public let scrollGapMs = 300.0

let specialKeys: [Int: String] = [
    36: "return", 48: "tab", 53: "escape", 117: "forwarddelete", 123: "left", 124: "right", 125: "down", 126: "up",
    115: "home", 119: "end", 116: "pageup", 121: "pagedown",
    122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12",
]

func modPrefix(_ m: Mods) -> String {
    var s = ""
    if m.contains(.ctrl) { s += "ctrl+" }; if m.contains(.opt) { s += "opt+" }
    if m.contains(.shift) { s += "shift+" }; if m.contains(.cmd) { s += "cmd+" }
    return s
}

/// Turns raw events (already in time order) into ledger events: down/drag/up -> click, double-click or drag;
/// scroll bursts -> one scroll; key presses -> typed text runs and shortcuts; focus changes -> app.focus.
public func mergeEvents(_ raw: [RawEvent], clock: SessionClock, redact: Bool) -> [LedgerEvent] {
    var out: [LedgerEvent] = []
    func stamp(_ t: Double) -> (Int64, Int) { (clock.anchorEpochMs + Int64(t.rounded()), Int((t - clock.videoStartMs).rounded())) }
    func pt(_ x: Double, _ y: Double) -> Point { Point(x: Int(x.rounded()), y: Int(y.rounded())) }

    // mouse state
    var down: RawEvent?; var dragged = false
    // typing run
    var run: (t: Double, last: Double, text: String)?
    // scroll burst
    var scroll: (first: RawEvent, lastT: Double, dx: Double, dy: Double)?
    var lastClickIdx: Int?; var lastClickT = -1e9

    func flushRun() {
        guard let r = run else { return }; run = nil
        guard !r.text.isEmpty else { return }
        let (e, v) = stamp(r.t)
        out.append(LedgerEvent(t_epoch_ms: e, t_video_ms: v, type: "key.type", duration_ms: Int((r.last - r.t).rounded()),
                               text: redact ? "[redacted]" : r.text))
    }
    func flushScroll() {
        guard let s = scroll else { return }; scroll = nil
        let (e, v) = stamp(s.first.t)
        out.append(LedgerEvent(t_epoch_ms: e, t_video_ms: v, type: "mouse.scroll", pos: pt(s.first.x, s.first.y),
                               duration_ms: Int((s.lastT - s.first.t).rounded()), scroll_dx: Int(s.dx.rounded()), scroll_dy: Int(s.dy.rounded())))
    }

    for ev in raw {
        if ev.kind != .scroll { flushScroll() }
        switch ev.kind {
        case .down:
            flushRun(); down = ev; dragged = false
        case .drag:
            if down != nil { if hypot(ev.x - down!.x, ev.y - down!.y) >= dragThresholdPx { dragged = true } }
        case .up:
            guard let d = down else { break }
            down = nil
            let (e, v) = stamp(d.t)
            if dragged {
                out.append(LedgerEvent(t_epoch_ms: e, t_video_ms: v, type: "mouse.drag", pos: pt(d.x, d.y), pos_end: pt(ev.x, ev.y),
                                       duration_ms: Int((ev.t - d.t).rounded()), target: d.target))
            } else if d.clickState >= 2, let i = lastClickIdx, d.t - lastClickT <= 1000 {
                // second click of a pair: replace the first click with one double-click at the first click's time.
                out[i].type = "mouse.doubleclick"; lastClickIdx = nil
                out[i].target = out[i].target ?? d.target
            } else {
                out.append(LedgerEvent(t_epoch_ms: e, t_video_ms: v, type: "mouse.click", pos: pt(d.x, d.y), target: d.target))
                lastClickIdx = out.count - 1; lastClickT = d.t
            }
        case .scroll:
            if var s = scroll, ev.t - s.lastT <= scrollGapMs { s.lastT = ev.t; s.dx += ev.dx; s.dy += ev.dy; scroll = s }
            else { flushScroll(); scroll = (ev, ev.t, ev.dx, ev.dy) }
        case .focus:
            flushRun()
            let (e, v) = stamp(ev.t)
            out.append(LedgerEvent(t_epoch_ms: e, t_video_ms: v, type: "app.focus", text: ev.chars))
        case .key:
            if let r = run, ev.t - r.last > typeGapMs { flushRun() }
            let m = ev.mods
            let isShortcut = m.contains(.cmd) || m.contains(.ctrl)
            if !isShortcut && ev.keyCode == 51 {   // delete: edit the run, else it is a key
                if var r = run, !r.text.isEmpty { r.text.removeLast(); r.last = ev.t; run = r; break }
            }
            let name = ev.keyCode == 49 && isShortcut ? "space" : specialKeys[ev.keyCode] ?? (ev.keyCode == 51 ? "delete" : nil)
            if isShortcut || name != nil {
                flushRun()
                let (e, v) = stamp(ev.t)
                let base = name ?? ev.chars.lowercased()
                out.append(LedgerEvent(t_epoch_ms: e, t_video_ms: v, type: "key.shortcut", text: modPrefix(m) + base))
            } else if !ev.chars.isEmpty {
                if run == nil { run = (ev.t, ev.t, "") }
                run!.text += ev.chars; run!.last = ev.t
            }
        }
    }
    flushRun(); flushScroll()
    return out.sorted { $0.t_video_ms < $1.t_video_ms }
}

public func ledgerJSONL(_ events: [LedgerEvent]) throws -> String {
    let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try events.map { String(data: try enc.encode($0), encoding: .utf8)! }.joined(separator: "\n") + (events.isEmpty ? "" : "\n")
}
