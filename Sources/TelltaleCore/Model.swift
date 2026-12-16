import Foundation

public struct Mods: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let shift = Mods(rawValue: 1), ctrl = Mods(rawValue: 2), opt = Mods(rawValue: 4), cmd = Mods(rawValue: 8)
}

/// One input event as the tap saw it. `t` is milliseconds since the session anchor (monotonic clock).
public struct RawEvent: Sendable {
    public enum Kind: Sendable { case down, up, drag, scroll, key, focus }
    public var kind: Kind
    public var t: Double
    public var x = 0.0, y = 0.0
    public var clickState = 1       // down/up: 1 single, 2 double
    public var dx = 0.0, dy = 0.0   // scroll
    public var keyCode = -1
    public var chars = ""           // key: characters; focus: app name
    public var mods: Mods = []
    public var target: Target?      // down: filled after the fact by the recorder's TargetReader
    public init(kind: Kind, t: Double) { self.kind = kind; self.t = t }
}

public struct Point: Codable, Equatable, Sendable { public var x: Int; public var y: Int
    public init(x: Int, y: Int) { self.x = x; self.y = y } }

/// One ledger line. Brief fields are always written (null when they do not apply);
/// pos_end, duration_ms, scroll_dx/dy appear only on the types that need them.
public struct LedgerEvent: Codable, Equatable, Sendable {
    public var t_epoch_ms: Int64
    public var t_video_ms: Int
    public var type: String
    public var pos: Point?
    public var pos_end: Point?
    public var duration_ms: Int?
    public var scroll_dx: Int?
    public var scroll_dy: Int?
    public var target: Target?   // clicks and drags; null when nothing answered, and on other types
    public var text: String?
    public var source = "os"

    enum CodingKeys: String, CodingKey { case t_epoch_ms, t_video_ms, type, pos, pos_end, duration_ms, scroll_dx, scroll_dy, target, text, source }

    public init(t_epoch_ms: Int64, t_video_ms: Int, type: String, pos: Point? = nil, pos_end: Point? = nil,
                duration_ms: Int? = nil, scroll_dx: Int? = nil, scroll_dy: Int? = nil, target: Target? = nil, text: String? = nil) {
        self.t_epoch_ms = t_epoch_ms; self.t_video_ms = t_video_ms; self.type = type; self.pos = pos
        self.pos_end = pos_end; self.duration_ms = duration_ms; self.scroll_dx = scroll_dx; self.scroll_dy = scroll_dy
        self.target = target; self.text = text
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(t_epoch_ms, forKey: .t_epoch_ms); try c.encode(t_video_ms, forKey: .t_video_ms)
        try c.encode(type, forKey: .type)
        if let pos { try c.encode(pos, forKey: .pos) } else { try c.encodeNil(forKey: .pos) }
        try c.encodeIfPresent(pos_end, forKey: .pos_end); try c.encodeIfPresent(duration_ms, forKey: .duration_ms)
        try c.encodeIfPresent(scroll_dx, forKey: .scroll_dx); try c.encodeIfPresent(scroll_dy, forKey: .scroll_dy)
        if let target { try c.encode(target, forKey: .target) } else { try c.encodeNil(forKey: .target) }
        if let text { try c.encode(text, forKey: .text) } else { try c.encodeNil(forKey: .text) }
        try c.encode(source, forKey: .source)
    }
}

/// The one clock relation of a session: wall clock read once, everything else is an offset.
public struct SessionClock: Sendable {
    public var anchorEpochMs: Int64
    public var videoStartMs: Double   // offset of the first video frame from the anchor
    public init(anchorEpochMs: Int64, videoStartMs: Double) { self.anchorEpochMs = anchorEpochMs; self.videoStartMs = videoStartMs }
}
