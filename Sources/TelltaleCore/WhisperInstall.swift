import AVFoundation
import CryptoKit
import Foundation

/// A Whisper model the Install button can download. URL, size and SHA-256 are pinned (TEL-23): the checksum is the
/// one Hugging Face publishes for the file (its LFS oid), at a fixed commit of the repo.
public struct WhisperModel: Equatable, Sendable {
    public var id: String, title: String, fileName: String
    public var url: URL
    public var bytes: Int64
    public var sha256: String
    public init(id: String, title: String, fileName: String, url: URL, bytes: Int64, sha256: String) {
        self.id = id; self.title = title; self.fileName = fileName; self.url = url; self.bytes = bytes; self.sha256 = sha256
    }

    static let repo = "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/"
    /// The default (Cameron, TEL-23 #30449).
    public static let small = WhisperModel(id: "small.en-q5_1", title: "Whisper small.en (quantised)", fileName: "ggml-small.en-q5_1.bin",
        url: URL(string: repo + "ggml-small.en-q5_1.bin")!, bytes: 190_098_681,
        sha256: "bfdff4894dcb76bbf647d56263ea2a96645423f1669176f4844a1bf8e478ad30")
    /// The light option: smaller and faster, but it merges sentences.
    public static let base = WhisperModel(id: "base.en-q5_1", title: "Whisper base.en (quantised, light)", fileName: "ggml-base.en-q5_1.bin",
        url: URL(string: repo + "ggml-base.en-q5_1.bin")!, bytes: 59_721_011,
        sha256: "4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f")
    /// Best first: the one a transcription uses when several are installed.
    public static let all = [small, base]
}

/// `~/Library/Application Support/Telltale/models`: Telltale's own folder.
public func modelsFolder(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
    home.appendingPathComponent("Library/Application Support/Telltale/models", isDirectory: true)
}

extension WhisperModel {
    public func path(in folder: URL) -> URL { folder.appendingPathComponent(fileName) }
    /// A file counts as installed only at its pinned size. Install moves a file here only after the checksum matched.
    public func isInstalled(in folder: URL) -> Bool {
        let n = (try? FileManager.default.attributesOfItem(atPath: path(in: folder).path)[.size] as? NSNumber)?.int64Value
        return n == bytes
    }
    public static func installed(in folder: URL) -> WhisperModel? { all.first { $0.isInstalled(in: folder) } }
}

public func sha256Hex(of file: URL) throws -> String {
    let h = try FileHandle(forReadingFrom: file); defer { try? h.close() }
    var hash = SHA256()
    while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { hash.update(data: d) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

public enum InstallError: Error, CustomStringConvertible, Equatable {
    case download(String), size(got: Int64, want: Int64), checksum(got: String, want: String)
    public var description: String {
        switch self {
        case .download(let d): return "The download failed: \(d)"
        case .size(let g, let w): return "The file is \(g) bytes, not the \(w) expected. It was deleted."
        case .checksum: return "The file does not match its published SHA-256 checksum. It was deleted and nothing was installed."
        }
    }
}

/// Downloads a model, checks its size and SHA-256, and only then moves it into `folder`. This is the one network
/// call Telltale makes, and it only runs from `install`. A file that fails either check is deleted.
public final class ModelInstaller: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let model: WhisperModel, folder: URL
    let onProgress: @Sendable (Int64, Int64) -> Void
    var continuation: CheckedContinuation<URL, Error>?
    var staged: URL?, stageError: Error?
    public init(model: WhisperModel, folder: URL, onProgress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }) {
        self.model = model; self.folder = folder; self.onProgress = onProgress
    }

    public func install() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appendingPathComponent(model.fileName + ".part")
        try? FileManager.default.removeItem(at: part)
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let tmp: URL = try await withCheckedThrowingContinuation { c in
                continuation = c
                session.downloadTask(with: model.url).resume()
            }
            try FileManager.default.moveItem(at: tmp, to: part)
        } catch { throw InstallError.download(error.localizedDescription) }
        do {
            let got = (try FileManager.default.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.int64Value ?? -1
            guard got == model.bytes else { throw InstallError.size(got: got, want: model.bytes) }
            let sum = try sha256Hex(of: part)
            guard sum == model.sha256 else { throw InstallError.checksum(got: sum, want: model.sha256) }
            let dest = model.path(in: folder)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: part, to: dest)
        } catch {
            try? FileManager.default.removeItem(at: part)
            throw error
        }
    }

    public func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData n: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
        onProgress(w, e > 0 ? e : model.bytes)
    }
    public func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The system deletes `location` when this returns: move it now.
        if let r = t.response as? HTTPURLResponse, r.statusCode != 200 { stageError = InstallError.download("HTTP \(r.statusCode)"); return }
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-model-\(UUID().uuidString)")
        do { try FileManager.default.moveItem(at: location, to: keep); staged = keep } catch { stageError = error }
    }
    public func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let c = continuation; continuation = nil
        if let error { c?.resume(throwing: error) }
        else if let e = stageError { c?.resume(throwing: e) }
        else if let u = staged { c?.resume(returning: u) }
        else { c?.resume(throwing: InstallError.download("no file")) }
    }
}

// MARK: what the app runs after a recording

/// The command driver set up the way the install leaves it: `whisper-cli` and the Silero VAD file sit in the app's
/// Resources, the model in Telltale's folder. Nothing for the user to set.
public func installedTranscriber(resources: URL, models: URL) -> CommandTranscriber? {
    let cli = resources.appendingPathComponent("whisper-cli"), vad = resources.appendingPathComponent("ggml-silero-v5.1.2.bin")
    guard let m = WhisperModel.installed(in: models), FileManager.default.isExecutableFile(atPath: cli.path),
          FileManager.default.fileExists(atPath: vad.path) else { return nil }
    return CommandTranscriber(command: cli.path, args: ["-m", m.path(in: models).path, "-f", "{wav}", "-oj", "-of", "{out}", "-np", "--vad", "-vm", vad.path])
}

/// Decodes the audio track of `video.mp4` to a 16 kHz mono 16-bit WAV that starts at the start of the video's timeline.
public func extractWav16k(from media: URL, to wav: URL) async throws {
    let asset = AVURLAsset(url: media)
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw TranscribeError("\(media.lastPathComponent) has no audio track") }
    let lead = max(0, try await track.load(.timeRange).start.seconds)
    let reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
    reader.add(out)
    guard reader.startReading() else { throw TranscribeError("cannot read audio: \(reader.error?.localizedDescription ?? "?")") }
    var pcm = Data(count: Int((lead * 16000).rounded()) * 2)
    while let sb = out.copyNextSampleBuffer() {
        guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
        var len = 0; var ptr: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let ptr else { continue }
        pcm.append(UnsafeBufferPointer(start: UnsafeRawPointer(ptr).assumingMemoryBound(to: UInt8.self), count: len))
    }
    if reader.status == .failed { throw TranscribeError("cannot read audio: \(reader.error?.localizedDescription ?? "?")") }
    try wavFile(pcm16: pcm).write(to: wav)
}

func wavFile(pcm16 pcm: Data) -> Data {
    func le32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
    func le16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
    var d = Data("RIFF".utf8); d += le32(36 + pcm.count); d += Data("WAVEfmt ".utf8); d += le32(16)
    d += le16(1); d += le16(1); d += le32(16000); d += le32(32000); d += le16(2); d += le16(16)
    d += Data("data".utf8); d += le32(pcm.count); d += pcm
    return d
}

/// Transcribes `<bundle>/video.mp4` with `driver` and merges the sentences into the bundle's ledger.jsonl and
/// transcript.json, as `telltale transcribe` does. Returns the number of sentences.
@discardableResult
public func transcribeBundle(_ dir: URL, driver: Transcriber) async throws -> Int {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: tmp) }
    try await extractWav16k(from: dir.appendingPathComponent("video.mp4"), to: tmp)
    let sentences = snapToSpeech(splitSentences(try driver.transcribe(wav: tmp)), wav: try Data(contentsOf: tmp))
    let man = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("manifest.json"))) as? [String: Any]
    guard let anchor = (man?["anchor"] as? [String: Any])?["wall_epoch_ms"] as? NSNumber,
          let start = (man?["video"] as? [String: Any])?["start_offset_ms"] as? NSNumber else { throw TranscribeError("manifest.json lacks the anchor or video start") }
    let clock = SessionClock(anchorEpochMs: anchor.int64Value, videoStartMs: start.doubleValue)
    let text = try String(contentsOf: dir.appendingPathComponent("ledger.jsonl"), encoding: .utf8)
    let old = try text.split(separator: "\n").map { try JSONDecoder().decode(LedgerEvent.self, from: Data($0.utf8)) }
    try ledgerJSONL(mergeSpeech(into: old, sentences: sentences, clock: clock)).write(to: dir.appendingPathComponent("ledger.jsonl"), atomically: true, encoding: .utf8)
    try transcriptJSON(sentences).write(to: dir.appendingPathComponent("transcript.json"), atomically: true, encoding: .utf8)
    return sentences.count
}
