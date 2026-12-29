import Foundation

public struct ZipError: Error, CustomStringConvertible {
    public let description: String
}

/// Zips a finished bundle folder to `<folder>.zip` beside it, with the folder as the one top-level entry.
/// Written under a hidden temporary name and renamed on success, so a failure, a full disk or a kill never leaves a truncated
/// `session-*.zip`. The folder is kept. `tool` is `ditto`; tests pass another path to force a failure.
@discardableResult
public func zipBundle(_ dir: URL, tool: String = "/usr/bin/ditto") throws -> URL {
    let fm = FileManager.default
    let parent = dir.deletingLastPathComponent()
    let final = parent.appendingPathComponent(dir.lastPathComponent + ".zip")
    let partial = parent.appendingPathComponent(".\(dir.lastPathComponent).zip.partial")
    try? fm.removeItem(at: partial)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = ["-c", "-k", "--keepParent", dir.path, partial.path]
    let err = Pipe()
    p.standardError = err; p.standardOutput = FileHandle.nullDevice
    do {
        try p.run()
        let text = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw ZipError(description: String(decoding: text, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "ditto exited \(p.terminationStatus)")
        }
        try? fm.removeItem(at: final)
        try fm.moveItem(at: partial, to: final)
    } catch {
        try? fm.removeItem(at: partial)
        throw error
    }
    return final
}

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }
