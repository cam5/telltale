import Foundation

/// Where Telltale.app puts bundles: `~/Movies/Telltale`, outside any git repository.
public func defaultBundleRoot(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
    home.appendingPathComponent("Movies/Telltale", isDirectory: true)
}

/// `session-2026-12-17-091500`: local time, to the second, so folders sort in the order they were made.
public func sessionFolderName(_ date: Date, timeZone: TimeZone = .current) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = "yyyy-MM-dd-HHmmss"
    return "session-" + f.string(from: date)
}

/// The newest `session-*` folder under `root`, or nil. A `session-*.zip` beside it is not a bundle.
public func latestBundle(in root: URL) -> URL? {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
    return names.filter { n in
        var isDir: ObjCBool = false
        return n.hasPrefix("session-") && FileManager.default.fileExists(atPath: root.appendingPathComponent(n).path, isDirectory: &isDir) && isDir.boolValue
    }.sorted().last.map { root.appendingPathComponent($0, isDirectory: true) }
}

/// What the menu bar shows and allows, from where a recording stands.
public enum ControlState: Equatable {
    case idle, starting, recording, paused, stopping

    public var canStart: Bool { self == .idle }
    public var canPause: Bool { self == .recording }
    public var canResume: Bool { self == .paused }
    public var canStop: Bool { self == .recording || self == .paused }
    /// SF Symbol for the status item: a different one for each of idle, recording and paused.
    public var symbol: String {
        switch self {
        case .idle: return "circle"
        case .starting, .stopping: return "circle.dotted"
        case .recording: return "record.circle.fill"
        case .paused: return "pause.circle.fill"
        }
    }
    public var label: String {
        switch self {
        case .idle: return "Telltale: not recording"
        case .starting: return "Telltale: starting"
        case .recording: return "Telltale: recording"
        case .paused: return "Telltale: paused"
        case .stopping: return "Telltale: finishing the bundle"
        }
    }
}
