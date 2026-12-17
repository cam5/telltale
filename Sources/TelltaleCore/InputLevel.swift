// The menu's audio input choice and the level meter's arithmetic. No capture and no permission.
import Foundation

/// What the menu remembers about the input: nothing yet, "None (no mic)", or one device by UID.
public enum InputChoice: Equatable, Sendable {
    case unset
    case none
    case device(uid: String)

    /// UserDefaults string. The prefix keeps a device whose UID is "none" apart from the no-mic choice.
    public var stored: String? {
        switch self { case .unset: nil; case .none: "none"; case .device(let u): "uid:" + u }
    }
    public init(stored: String?) {
        switch stored {
        case nil: self = .unset
        case "none": self = .none
        case let s? where s.hasPrefix("uid:"): self = .device(uid: String(s.dropFirst(4)))
        default: self = .unset
        }
    }
}

/// What the choice means right now, given the inputs that are connected.
public enum InputResolution: Equatable, Sendable {
    case noMic
    case systemDefault(AudioInputDevice?)       // never chosen: record the default, as the CLI does without --input
    case device(AudioInputDevice)
    case notConnected(uid: String)              // remembered, absent: never replaced by another input

    /// Start stays off for a remembered device that is not connected, and for no default input at all.
    public var canStart: Bool {
        switch self {
        case .notConnected: false
        case .systemDefault(let d): d != nil
        default: true
        }
    }
    public var mic: Bool { if case .noMic = self { false } else { true } }
    /// `Options.input`: nil records the system default.
    public var device: AudioInputDevice? { if case .device(let d) = self { d } else { nil } }
}

public func resolveInput(_ choice: InputChoice, connected: [AudioInputDevice]) -> InputResolution {
    switch choice {
    case .none: .noMic
    case .unset: .systemDefault(connected.first(where: \.isDefault))
    case .device(let uid):
        if let d = connected.first(where: { $0.uid == uid }) { .device(d) } else { .notConnected(uid: uid) }
    }
}

/// Peak absolute sample of one channel, 0 to 1.
public func peakSample(_ samples: UnsafePointer<Float>, count: Int) -> Float {
    var p: Float = 0
    for i in 0..<count { let a = abs(samples[i]); if a > p { p = a } }
    return p
}

public enum MeterState: Equatable, Sendable {
    case waiting                  // no buffer yet
    case noSignal                 // flat zero for a while: a closed lid, a dead input
    case level(Float)             // peak in dBFS, at most 0
}

/// Peak of the latest buffers, and how long every sample has been exactly zero. Written from the audio thread, read from
/// the main thread. A live mic never reads exactly zero (its noise floor is above it), so a flat zero is a dead input.
public final class LevelTracker: @unchecked Sendable {
    public static let noSignalAfter = 1.0     // seconds of flat zero before the meter says so
    private let lock = NSLock()
    private var peak: Float = 0, zeroSeconds = 0.0, seen = false

    public init() {}
    public func add(peak p: Float, seconds: Double) {
        lock.lock(); defer { lock.unlock() }
        seen = true; peak = p
        zeroSeconds = p == 0 ? zeroSeconds + seconds : 0
    }
    public func reset() { lock.lock(); peak = 0; zeroSeconds = 0; seen = false; lock.unlock() }
    public var state: MeterState {
        lock.lock(); defer { lock.unlock() }
        guard seen else { return .waiting }
        if zeroSeconds >= Self.noSignalAfter { return .noSignal }
        return .level(peak <= 0 ? -120 : max(-120, 20 * log10(peak)))
    }
}

/// The menu line: eight cells from -60 dBFS to 0, then the dB; "No signal" for a flat zero.
public func meterText(_ s: MeterState) -> String {
    switch s {
    case .waiting: return "Level: waiting for the input…"
    case .noSignal: return "Level: NO SIGNAL (flat zero): lid closed or input dead"
    case .level(let db):
        let on = Int(((max(-60, db) + 60) / 60 * 8).rounded())
        return "Level: " + String(repeating: "▮", count: on) + String(repeating: "▯", count: 8 - on) + (db <= -120 ? " silent" : String(format: " %.0f dB", db))
    }
}
