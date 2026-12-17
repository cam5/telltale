import Foundation

/// One stretch of speech from a transcriber, in milliseconds from the start of the WAV (which is the start of
/// `video.mp4`'s timeline). `words` is optional; sentence level is all the ledger needs.
public struct Segment: Codable, Equatable, Sendable {
    public var start: Int, end: Int
    public var text: String
    public var words: [Segment]?
    public init(start: Int, end: Int, text: String, words: [Segment]? = nil) { self.start = start; self.end = end; self.text = text; self.words = words }
}

/// What every driver (command, model folder, click-to-install) provides: a 16 kHz mono WAV in, segments out.
public protocol Transcriber { func transcribe(wav: URL) throws -> [Segment] }

public struct TranscribeError: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}

// MARK: command driver

/// Runs an executable with an argument template. `{wav}` is the WAV path; `{out}` is a prefix the tool writes
/// its result to (`{out}.json`, `.vtt` or `.srt`, as whisper-cli's `-of {out} -oj` does). Without `{out}` the
/// result is read from stdout. The format (whisper.cpp JSON, Telltale JSON, SRT, VTT) is detected from the text.
public struct CommandTranscriber: Transcriber {
    public var command: String, args: [String]
    public init(command: String, args: [String]) { self.command = command; self.args = args }

    public func transcribe(wav: URL) throws -> [Segment] {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let out = tmp.appendingPathComponent("out").path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: command.contains("/") ? command : "/usr/bin/env")
        let a = args.map { $0.replacingOccurrences(of: "{wav}", with: wav.path).replacingOccurrences(of: "{out}", with: out) }
        p.arguments = command.contains("/") ? a : [command] + a
        let so = Pipe(); p.standardOutput = so; p.standardError = FileHandle.standardError
        try p.run()
        let data = so.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw TranscribeError("\(command) exited with status \(p.terminationStatus)") }
        var text = String(decoding: data, as: UTF8.self)
        if args.contains(where: { $0.contains("{out}") }) {
            guard let f = ["json", "vtt", "srt"].map({ out + "." + $0 }).first(where: FileManager.default.fileExists) else {
                throw TranscribeError("\(command) wrote no \(out).json, .vtt or .srt")
            }
            text = try String(contentsOfFile: f, encoding: .utf8)
        }
        return try parseTranscript(text)
    }
}

/// Reads whisper.cpp JSON (`transcription[].offsets`), Telltale JSON (an array, or `{"segments": [...]}`, of
/// `{start, end, text, words?}` in seconds), SRT or VTT.
public func parseTranscript(_ text: String) throws -> [Segment] {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.hasPrefix("{") || t.hasPrefix("[") {
        let j = try JSONSerialization.jsonObject(with: Data(t.utf8))
        if let o = j as? [String: Any], let tr = o["transcription"] as? [[String: Any]] {
            return try tr.map {
                guard let off = $0["offsets"] as? [String: Any], let f = off["from"] as? NSNumber, let e = off["to"] as? NSNumber, let s = $0["text"] as? String
                else { throw TranscribeError("whisper.cpp JSON: a segment lacks offsets or text") }
                return Segment(start: f.intValue, end: e.intValue, text: s)
            }
        }
        let arr = (j as? [[String: Any]]) ?? ((j as? [String: Any])?["segments"] as? [[String: Any]])
        guard let arr else { throw TranscribeError("JSON is neither whisper.cpp output nor Telltale JSON") }
        func seg(_ d: [String: Any]) throws -> Segment {
            guard let s = (d["start"] as? NSNumber)?.doubleValue, let e = (d["end"] as? NSNumber)?.doubleValue, let x = d["text"] as? String
            else { throw TranscribeError("Telltale JSON: a segment needs start, end and text") }
            return Segment(start: Int((s * 1000).rounded()), end: Int((e * 1000).rounded()), text: x,
                           words: try (d["words"] as? [[String: Any]])?.map(seg))
        }
        return try arr.map(seg)
    }
    return try parseCues(t)
}

/// SRT and VTT cues: a line `HH:MM:SS,mmm --> HH:MM:SS,mmm` (or `.mmm`, hours optional in VTT), then text lines.
func parseCues(_ t: String) throws -> [Segment] {
    func ms(_ s: Substring) -> Int? {
        let p = s.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == ":" }).map(String.init)
        guard p.count >= 2, p.count <= 3, let sec = Double(p.last!.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let h = p.count == 3 ? Int(p[0]) : 0, m = Int(p[p.count - 2])
        guard let h, let m else { return nil }
        return (h * 3600 + m * 60) * 1000 + Int((sec * 1000).rounded())
    }
    var out: [Segment] = [], cur: (Int, Int, [String])?
    func flush() { if let c = cur { out.append(Segment(start: c.0, end: c.1, text: c.2.joined(separator: " "))) }; cur = nil }
    for line in t.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
        if line.contains("-->") {
            flush()
            let parts = line.components(separatedBy: "-->")
            // VTT may add cue settings after the end time.
            if let s = ms(Substring(parts[0])), let e = ms(Substring(parts[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "")) { cur = (s, e, []) }
        } else if line.trimmingCharacters(in: .whitespaces).isEmpty { flush() }
        else if cur != nil { cur!.2.append(line.trimmingCharacters(in: .whitespaces)) }
    }
    flush()
    guard !out.isEmpty else { throw TranscribeError("no cues found: not SRT, VTT, whisper.cpp JSON or Telltale JSON") }
    return out
}

// MARK: sentence splitter

/// Makes each output segment exactly one sentence: joins segments that stop mid-sentence and splits segments that
/// hold several. A sentence ends at `.`, `?` or `!` (closing quotes or brackets allowed) followed by a space or the
/// end. Times come from `words` when a segment has them, else are spread over the segment by character count.
public func splitSentences(_ segs: [Segment]) -> [Segment] {
    // One stream of characters, each with the time it starts and ends.
    var chars: [(Character, Double, Double)] = []
    for s in segs.sorted(by: { $0.start < $1.start }) {
        let text = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { continue }
        if !chars.isEmpty { chars.append((" ", chars.last!.2, chars.last!.2)) }
        var spans: [(Range<Int>, Double, Double)] = []   // character ranges with known times
        if let ws = s.words, !ws.isEmpty {
            var at = 0, ok = true
            for w in ws {
                let wt = w.text.trimmingCharacters(in: .whitespaces)
                guard let r = Array(text).indices.dropFirst(at).first(where: { text.dropFirst($0).hasPrefix(wt) }) else { ok = false; break }
                spans.append((r..<(r + wt.count), Double(w.start), Double(w.end))); at = r + wt.count
            }
            if !ok { spans = [] }
        }
        if spans.isEmpty { spans = [(0..<text.count, Double(s.start), Double(s.end))] }
        let arr = Array(text)
        for (i, c) in arr.enumerated() {
            if let sp = spans.first(where: { $0.0.contains(i) }) {
                let n = Double(sp.0.count), k = Double(i - sp.0.lowerBound)
                chars.append((c, sp.1 + (sp.2 - sp.1) * k / n, sp.1 + (sp.2 - sp.1) * (k + 1) / n))
            } else {   // between words: sit at the previous character's end
                let t = chars.last?.2 ?? Double(s.start); chars.append((c, t, t))
            }
        }
    }
    var out: [Segment] = [], from = 0
    let closers: Set<Character> = ["\"", "'", ")", "]", "”", "’"]
    func emit(_ a: Int, _ b: Int) {   // chars[a..<b]
        let t = String(chars[a..<b].map(\.0)).trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let f = chars[a..<b].first(where: { !$0.0.isWhitespace }), let l = chars[a..<b].last(where: { !$0.0.isWhitespace }) else { return }
        out.append(Segment(start: Int(f.1.rounded()), end: Int(l.2.rounded()), text: t))
    }
    var i = 0
    while i < chars.count {
        if ".?!".contains(chars[i].0) {
            var j = i + 1
            while j < chars.count, closers.contains(chars[j].0) || ".?!".contains(chars[j].0) { j += 1 }
            if j == chars.count || chars[j].0.isWhitespace { emit(from, j); from = j; i = j; continue }
        }
        i += 1
    }
    emit(from, chars.count)
    return out
}

// MARK: merge into the session

/// `speech.segment` events for the ledger: `text` is the sentence, `t_video_ms` its start, `duration_ms` its length.
/// Only existing ledger fields are used.
public func speechEvents(_ sentences: [Segment], clock: SessionClock) -> [LedgerEvent] {
    sentences.map {
        LedgerEvent(t_epoch_ms: clock.anchorEpochMs + Int64((clock.videoStartMs).rounded()) + Int64($0.start), t_video_ms: $0.start,
                    type: "speech.segment", duration_ms: $0.end - $0.start, text: $0.text)
    }
}

/// Existing ledger lines plus the sentences, in video-time order (stable: ties keep the existing event first).
public func mergeSpeech(into ledger: [LedgerEvent], sentences: [Segment], clock: SessionClock) -> [LedgerEvent] {
    let all = ledger.filter { $0.type != "speech.segment" } + speechEvents(sentences, clock: clock)
    return all.enumerated().sorted { ($0.element.t_video_ms, $0.offset) < ($1.element.t_video_ms, $1.offset) }.map(\.element)
}

/// `transcript.json`: the sentences as `{start_ms, end_ms, text}`.
public func transcriptJSON(_ sentences: [Segment]) throws -> String {
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    struct S: Encodable { var start_ms: Int, end_ms: Int, text: String }
    struct T: Encodable { var segments: [S] }
    return String(decoding: try enc.encode(T(segments: sentences.map { S(start_ms: $0.start, end_ms: $0.end, text: $0.text) })), as: UTF8.self) + "\n"
}

// MARK: snap to the audio

/// Transcribers stretch a sentence over the silence around it (whisper.cpp ends one where the next begins). This
/// moves each sentence's start forward to its first voiced 10 ms frame and its end back to its last, never outward.
/// "Voiced" is relative to the recording: above 3% of its loud frames' level and four times its quiet frames'.
public func snapToSpeech(_ s: [Segment], wav: Data) -> [Segment] {
    guard let pcm = pcm16Mono16k(wav) else { return s }
    let frame = 160
    var rms: [Float] = []
    for i in stride(from: 0, to: pcm.count - frame + 1, by: frame) {
        var a: Float = 0; for k in i..<(i + frame) { a += pcm[k] * pcm[k] }
        rms.append((a / Float(frame)).squareRoot())
    }
    guard rms.count > 10 else { return s }
    let sorted = rms.sorted()
    let thr = max(sorted[sorted.count / 10] * 4, sorted[sorted.count * 95 / 100] * 0.03)
    return s.map { g in
        let a = max(0, min(rms.count - 1, g.start / 10)), b = max(a, min(rms.count - 1, (g.end - 1) / 10))
        guard let f = (a...b).first(where: { rms[$0] > thr }), let l = (a...b).last(where: { rms[$0] > thr }) else { return g }
        return Segment(start: max(g.start, f * 10), end: min(g.end, (l + 1) * 10), text: g.text)
    }
}

/// Samples (-1...1) of a 16-bit mono 16 kHz PCM WAV, or nil if it is anything else.
func pcm16Mono16k(_ d: Data) -> [Float]? {
    func u32(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 | Int(d[o + 2]) << 16 | Int(d[o + 3]) << 24 }
    func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
    guard d.count > 12, d.prefix(4) == Data("RIFF".utf8) else { return nil }
    var o = 12, ok = false
    while o + 8 <= d.count {
        let id = String(decoding: d[o..<(o + 4)], as: UTF8.self), n = u32(o + 4)
        if id == "fmt " { ok = o + 24 <= d.count && u16(o + 8) == 1 && u16(o + 10) == 1 && u32(o + 12) == 16000 && u16(o + 22) == 16 }
        if id == "data" {
            guard ok else { return nil }
            let end = min(d.count, o + 8 + n)
            return stride(from: o + 8, to: end - 1, by: 2).map { Float(Int16(truncatingIfNeeded: u16($0))) / 32768 }
        }
        o += 8 + n + (n & 1)
    }
    return nil
}
