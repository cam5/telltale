import Foundation
import FluidAudio
import TelltaleCore

/// Parakeet TDT 0.6B v3 read from a model folder already on disk (FluidAudio's shared folder by default).
/// It never downloads: `AsrModels.loadLocal` only opens files, and a missing folder is an error that says so.
public struct ParakeetTranscriber: Transcriber {
    public static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3")
    }
    public var folder: URL
    public init(folder: URL? = nil) { self.folder = folder ?? Self.defaultFolder }

    public func transcribe(wav: URL) throws -> [Segment] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
            throw TranscribeError("Parakeet v3 model folder not found at \(folder.path). Nothing was downloaded; install the model or set transcriber.path in settings.")
        }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        let folder = self.folder
        Task.detached {
            do {
                let models = try AsrModels.loadLocal(from: folder, version: .v3)
                let manager = AsrManager(config: .default)
                try await manager.loadModels(models)
                var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
                box.result = .success(try await manager.transcribe(wav, decoderState: &state))
            } catch { box.result = .failure(error) }
            sem.signal()
        }
        sem.wait()
        let r: ASRResult
        do { r = try box.result!.get() } catch let e as AsrModelsError {
            throw TranscribeError("Parakeet v3 model folder \(folder.path) is incomplete: \(e.localizedDescription). Nothing was downloaded.")
        }
        return Self.segments(from: r)
    }

    final class Box: @unchecked Sendable { var result: Result<ASRResult, Error>? }

    /// One segment holding the whole text, with a word per SentencePiece word (a token starting with a space begins one),
    /// so the sentence splitter takes sentence times from the words.
    static func segments(from r: ASRResult) -> [Segment] {
        guard let t = r.tokenTimings, !t.isEmpty else {
            return r.text.isEmpty ? [] : [Segment(start: 0, end: Int((r.duration * 1000).rounded()), text: r.text)]
        }
        var words: [Segment] = []
        for tok in t {
            let s = Int((tok.startTime * 1000).rounded()), e = Int((tok.endTime * 1000).rounded())
            // FluidAudio hands tokens with the SentencePiece word marker already turned into a leading space.
            let starts = tok.token.hasPrefix(" ") || tok.token.hasPrefix("\u{2581}")
            let piece = tok.token.replacingOccurrences(of: "\u{2581}", with: "").trimmingCharacters(in: .whitespaces)
            if starts || words.isEmpty { words.append(Segment(start: s, end: e, text: piece)) }
            else { words[words.count - 1].text += piece; words[words.count - 1].end = e }
        }
        words.removeAll { $0.text.isEmpty }
        guard let f = words.first, let l = words.last else { return [] }
        return [Segment(start: f.start, end: l.end, text: words.map(\.text).joined(separator: " "), words: words)]
    }
}
