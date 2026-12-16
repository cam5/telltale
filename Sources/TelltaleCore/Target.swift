import Foundation

/// What a click or drag acted on. The shape is a proposal until Cameron decides (TEL-6); only this type and
/// `LedgerEvent.target` know it.
public struct Target: Codable, Equatable, Sendable {
    public var role: String          // AX role, for example AXButton; AXSecureTextField for a password field
    public var title: String?        // the element's label, or macOS's name for its kind when it has none
    public var app: String?
    public var window: String?       // null outside a window (menu bar, menus, Dock)
    public init(role: String, title: String? = nil, app: String? = nil, window: String? = nil) {
        self.role = role; self.title = title; self.app = app; self.window = window
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(role, forKey: .role); try c.encode(title, forKey: .title)     // null, not left out
        try c.encode(app, forKey: .app); try c.encode(window, forKey: .window)
    }
}

/// One accessibility element. The system one is in AX.swift; tests use their own.
public protocol AXNode {
    func string(_ attribute: String) -> String?
    func node(_ attribute: String) -> AXNode?
}

public let targetTextLimit = 200

/// Reads the target from the element under the pointer. `AXValue` is asked of static text only (a label's text is its
/// value), never of a field, secure or not, and not at all with `redact`. `stop` is asked before each further read, so
/// a slow app or a pause ends it with what is already known.
public func readTarget(_ element: AXNode, app: String?, redact: Bool, stop: () -> Bool = { false }) -> Target? {
    func clean(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return String(s.prefix(targetTextLimit))
    }
    func ask(_ n: AXNode, _ a: String) -> String? { stop() ? nil : clean(n.string(a)) }
    func text(_ n: AXNode, role: String?) -> String? { role == "AXStaticText" && !redact ? ask(n, "AXValue") : nil }

    guard let role = ask(element, "AXRole") else { return nil }
    var t = Target(role: role, app: app)
    if ask(element, "AXSubrole") == "AXSecureTextField" { t.role = "AXSecureTextField" }
    t.title = ask(element, "AXTitle") ?? ask(element, "AXDescription")
    if t.title == nil, !stop(), let label = element.node("AXTitleUIElement") {
        t.title = ask(label, "AXTitle") ?? text(label, role: ask(label, "AXRole"))
    }
    t.title = t.title ?? text(element, role: role) ?? ask(element, "AXRoleDescription")
    if role == "AXWindow" { t.window = ask(element, "AXTitle") }
    else if !stop(), let w = element.node("AXWindow") { t.window = ask(w, "AXTitle") }
    return t
}

/// Runs target reads off the event tap. `read` only queues, so the tap callback never waits on another app. Reads run
/// side by side: one app that does not answer does not delay the next click's read.
public final class TargetReader: @unchecked Sendable {
    public struct Timing: Sendable { public var waitMs: Double; public var readMs: Double; public var found: Bool }
    /// x, y in global top-left points; `stop` turns true when the read should end.
    public typealias Lookup = @Sendable (_ x: Double, _ y: Double, _ stop: () -> Bool) -> Target?

    private let lookup: Lookup, budgetNs: UInt64, now: @Sendable () -> UInt64
    private let queue = DispatchQueue(label: "tt.target", qos: .userInitiated, attributes: .concurrent)
    private let group = DispatchGroup(), lock = NSLock()
    private var results: [Int: Target] = [:], timings: [Timing] = [], paused = false, closed = false, pending = 0

    public init(budgetMs: Int = 1000, now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }, lookup: @escaping Lookup) {
        self.lookup = lookup; self.budgetNs = UInt64(budgetMs) * 1_000_000; self.now = now
    }

    public func setPaused(_ p: Bool) { lock.withLock { paused = p } }

    /// `eventNs` is the event's time on the `now` clock, for the reported wait. The budget counts from the read's start.
    public func read(id: Int, x: Double, y: Double, eventNs: UInt64) {
        lock.withLock { pending += 1 }
        queue.async(group: group) { [self] in
            let start = now()
            let stop = { [self] in now() > start + budgetNs || lock.withLock { paused || closed } }
            let t = stop() ? nil : lookup(x, y, stop)
            let end = now()
            lock.withLock {
                pending -= 1
                guard !closed else { return }
                if let t { results[id] = t }
                timings.append(Timing(waitMs: Double(Int64(bitPattern: start &- eventNs)) / 1e6, readMs: Double(end - start) / 1e6, found: t != nil))
            }
        }
    }

    /// Waits for reads still out, at most `timeoutMs`; a read that has not answered by then is dropped.
    public func finish(timeoutMs: Int = 2000) -> (targets: [Int: Target], timings: [Timing], unanswered: Int) {
        _ = group.wait(timeout: .now() + .milliseconds(timeoutMs))
        return lock.withLock { closed = true; return (results, timings, pending) }
    }
}

/// One line for the recorder's log: how many presses got a target, and what the reads cost.
public func targetSummary(_ t: [TargetReader.Timing], unanswered: Int, tapMaxMs: Double) -> String {
    func spread(_ v: [Double]) -> String {
        let s = v.sorted()
        return s.isEmpty ? "-" : String(format: "median %.1f, max %.1f ms", s[s.count / 2], s[s.count - 1])
    }
    return "targets: \(t.filter(\.found).count) of \(t.count + unanswered) presses found, \(unanswered) unanswered; "
        + "read \(spread(t.map(\.readMs))); press to read start \(spread(t.map(\.waitMs))); "
        + String(format: "tap callback max %.2f ms", tapMaxMs)
}
