/// When the app may answer a quit. Counts the transcriptions and zips still running (a new recording can start
/// while an old one is being transcribed, so a flag would not do) and never answers while a recording is open.
public struct QuitGate: Equatable {
    public private(set) var jobs = 0
    private var requested = false, replied = false
    public init() {}

    public mutating func begin() { jobs += 1 }
    public mutating func end() { jobs = max(0, jobs - 1) }

    /// A quit was asked for. True: nothing is open, end now. False: wait, and call `settle` as work ends.
    public mutating func request(recording: Bool) -> Bool {
        requested = true
        return settle(recording: recording)
    }
    /// True exactly once: the first time a quit is pending and no recording or job remains.
    public mutating func settle(recording: Bool) -> Bool {
        guard requested, !replied, !recording, jobs == 0 else { return false }
        replied = true
        return true
    }
    public var quitPending: Bool { requested && !replied }
}
