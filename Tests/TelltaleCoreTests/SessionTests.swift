import Testing
import Foundation
@testable import TelltaleRecorder

@Test func folderNameIsLocalTimeToTheSecond() {
    let d = Date(timeIntervalSince1970: 1_797_498_900)   // 2026-12-17 09:15:00 UTC
    #expect(sessionFolderName(d, timeZone: TimeZone(identifier: "UTC")!) == "session-2026-12-17-091500")
    #expect(sessionFolderName(d, timeZone: TimeZone(identifier: "Asia/Tokyo")!) == "session-2026-12-17-181500")
}
@Test func bundleRootIsUnderMovies() {
    #expect(defaultBundleRoot(home: URL(fileURLWithPath: "/Users/x")).path == "/Users/x/Movies/Telltale")
}
@Test func latestBundleIsTheNewestSessionFolder() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tt-latest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(latestBundle(in: root) == nil)
    for n in ["session-2026-12-17-091500", "session-2026-12-17-101500", "notes", "session-2026-12-16-235959"] {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(n), withIntermediateDirectories: true)
    }
    #expect(latestBundle(in: root)?.lastPathComponent == "session-2026-12-17-101500")
}
@Test func controlsFollowTheState() {
    #expect(ControlState.idle.canStart && !ControlState.idle.canStop)
    #expect(ControlState.recording.canPause && ControlState.recording.canStop && !ControlState.recording.canStart && !ControlState.recording.canResume)
    #expect(ControlState.paused.canResume && ControlState.paused.canStop && !ControlState.paused.canPause)
    for s in [ControlState.starting, .stopping] { #expect(!s.canStart && !s.canPause && !s.canResume && !s.canStop) }
    #expect(Set([ControlState.idle, .recording, .paused].map(\.symbol)).count == 3)
}
@Test func pauseCallbackFiresOnTheToggle() {
    var o = Options(); o.mic = false; o.screen = false
    let r = Recorder(o)
    var seen: [Bool] = []
    r.onPauseChange = { seen.append($0) }
    r.pause(); r.pause(); #expect(r.isPaused)
    r.resume(); r.resume(); #expect(!r.isPaused)
    #expect(seen == [true, false])
}

// TEL-27: every bundle carries the agent guide, and the generated copies match docs/bundle-readme.md.
@Test func finishedBundleHasTheAgentReadme() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tt-readme-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    var o = Options(); o.mic = false; o.screen = false; o.out = dir.path
    let r = Recorder(o)
    try await r.start(); try await r.stop()
    let readme = try String(contentsOf: dir.appendingPathComponent("README.md"), encoding: .utf8)
    #expect(readme == bundleReadme + "\n")
    #expect(readme.contains("ledger.jsonl") && readme.contains("t_video_ms"))
    let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("manifest.json"))) as? [String: Any]
    #expect((manifest?["files"] as? [String])?.contains("README.md") == true)
}

// TEL-29: a zip beside its folder sorts after it, and is not a bundle.
@Test func latestBundleIgnoresZips() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tt-latestzip-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root.appendingPathComponent("session-2026-12-17-091500"), withIntermediateDirectories: true)
    try Data("zip".utf8).write(to: root.appendingPathComponent("session-2026-12-17-091500.zip"))
    #expect(latestBundle(in: root)?.lastPathComponent == "session-2026-12-17-091500")
}
