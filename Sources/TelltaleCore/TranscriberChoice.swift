import Foundation

/// Which transcriber the app uses after a recording (TEL-25). The stored value is the raw string in UserDefaults.
public enum TranscriberChoice: String, Sendable { case whisper, parakeet }

/// The files FluidAudio's Parakeet v3 folder must hold before the app offers it. Presence only; nothing is downloaded or opened.
public func parakeetFolderReady(_ folder: URL) -> Bool {
    let fm = FileManager.default
    return ["Encoder.mlmodelc", "Decoder.mlmodelc", "Preprocessor.mlmodelc", "JointDecisionv3.mlmodelc", "parakeet_v3_vocab.json"]
        .allSatisfy { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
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
