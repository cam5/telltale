import Testing
import Foundation
@testable import TelltaleCore

private func scratch() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("tt-zip-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}
private func bundle(in root: URL) throws -> (URL, [String: Data]) {
    let dir = root.appendingPathComponent("session-2026-12-17-091500", isDirectory: true)
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
    var files: [String: Data] = [:]
    for (name, n) in [("manifest.json", 200), ("transcript.json", 3_000), ("screen.mp4", 500_000), ("sub/audio.wav", 70_000), ("empty", 0)] {
        let d = Data((0..<n).map { _ in UInt8.random(in: 0...255) })
        try d.write(to: dir.appendingPathComponent(name)); files[name] = d
    }
    return (dir, files)
}

@Test func zipHoldsTheFolderAndEveryByte() throws {
    let root = scratch(); defer { try? FileManager.default.removeItem(at: root) }
    let (dir, files) = try bundle(in: root)
    let z = try zipBundle(dir)
    #expect(z.lastPathComponent == "session-2026-12-17-091500.zip" && z.deletingLastPathComponent().path == root.path)
    #expect(FileManager.default.fileExists(atPath: dir.path))      // the folder is kept
    let out = scratch(); defer { try? FileManager.default.removeItem(at: out) }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-x", "-k", z.path, out.path]
    try p.run(); p.waitUntilExit(); #expect(p.terminationStatus == 0)
    let top = try FileManager.default.contentsOfDirectory(atPath: out.path)
    #expect(top == ["session-2026-12-17-091500"])                  // one top-level folder
    for (name, d) in files {
        #expect(try Data(contentsOf: out.appendingPathComponent("session-2026-12-17-091500/" + name)) == d, "\(name)")
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["session-2026-12-17-091500", "session-2026-12-17-091500.zip"])
}

@Test func failedZipLeavesNoZipAndKeepsTheFolder() throws {
    let root = scratch(); defer { try? FileManager.default.removeItem(at: root) }
    let (dir, _) = try bundle(in: root)
    #expect(throws: (any Error).self) { try zipBundle(dir, tool: "/usr/bin/false") }
    #expect(throws: (any Error).self) { try zipBundle(dir, tool: "/nonexistent/ditto") }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["session-2026-12-17-091500"])
    // a missing folder is a failure too, with no file left behind
    #expect(throws: (any Error).self) { try zipBundle(root.appendingPathComponent("session-gone")) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["session-2026-12-17-091500"])
}
