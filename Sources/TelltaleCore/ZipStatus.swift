/// How the last zip job ended; shown at the menu bar icon until it fades.
public enum ZipOutcome: Equatable { case success, failure }

/// What the menu bar icon shows for the zip, apart from the normal icon.
public enum ZipMark: Equatable { case none, pending, zipping, success, failure }

/// Picks the zip mark. A recording (starting, recording or paused) always wins: its icon is never covered.
/// `waiting` counts jobs after Stop that have not started zipping (transcribing included), `zipping` those zipping now.
/// With any job open the status stays; the outcome of the last one shows only once none is left.
public func zipMark(recording: Bool, waiting: Int, zipping: Int, outcome: ZipOutcome?) -> ZipMark {
    if recording { return .none }
    if zipping > 0 { return .zipping }
    if waiting > 0 { return .pending }
    switch outcome {
    case .success?: return .success
    case .failure?: return .failure
    case nil: return .none
    }
}

/// Only the success and failure marks fade; any other mark (a job's status, the normal icon) stays fully opaque.
public func fadesMark(_ mark: ZipMark) -> Bool { mark == .success || mark == .failure }

/// Finder opens after a successful zip only when no recording is starting, running or paused (it would take focus mid-session)
/// and the app is not quitting. Skipped is skipped: it is not opened later.
public func opensFinder(recording: Bool, quitPending: Bool) -> Bool { !recording && !quitPending }
