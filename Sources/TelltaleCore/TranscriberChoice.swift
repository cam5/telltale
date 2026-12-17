import Foundation

/// Which transcriber the app uses after a recording (TEL-25). The stored value is the raw string in UserDefaults.
public enum TranscriberChoice: String, Sendable { case whisper, parakeet }

/// The files a Parakeet v3 model folder must hold before the app uses it. Presence only; nothing is downloaded or opened.
let parakeetFiles = ["Encoder.mlmodelc", "Decoder.mlmodelc", "Preprocessor.mlmodelc", "JointDecisionv3.mlmodelc", "parakeet_v3_vocab.json"]

/// Why a folder cannot serve as a Parakeet v3 model, in plain words; `nil` when it can.
public func parakeetFolderProblem(_ folder: URL) -> String? {
    let fm = FileManager.default
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { return "There is no folder at \(folder.path)." }
    let missing = parakeetFiles.filter { !fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
    return missing.isEmpty ? nil : "This is not a Parakeet v3 model folder; it lacks \(missing.joined(separator: ", "))."
}

public func parakeetFolderReady(_ folder: URL) -> Bool { parakeetFolderProblem(folder) == nil }

/// The scan behind "Scan for models": looks only in `models` (FluidAudio's folder) and its direct subfolders. `nil` when nothing there is a Parakeet v3 model.
public func scanForParakeet(in models: URL) -> URL? {
    let subs = (try? FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)) ?? []
    return ([models] + subs.sorted { $0.path < $1.path }).first(where: parakeetFolderReady)
}

/// The transcriber a recording gets. A stored choice wins while it is available; with one available that one is used
/// without asking; with both available and nothing stored, Whisper (the shipped default). `nil` when neither is available.
public func resolveTranscriber(stored: TranscriberChoice?, whisper: Bool, parakeet: Bool) -> TranscriberChoice? {
    switch (whisper, parakeet) {
    case (false, false): return nil
    case (true, false): return .whisper
    case (false, true): return .parakeet
    case (true, true): return stored ?? .whisper
    }
}
