import Foundation
import AppKit
import TelltaleCore
import TelltaleRecorder
import TelltaleParakeet

let usage = """
usage: telltale record --out DIR [--duration SECONDS] [--redact-text] [--input UID-OR-NAME | --no-mic] [--no-screen]
       telltale devices            list the audio inputs: UID and name, * marks the system default
       telltale overlay DIR [--mouse-delay-ms N] [--out FILE]
                                   regenerate DIR/overlay.ass (or FILE) from DIR/ledger.jsonl
       telltale transcribe DIR --wav FILE [--settings FILE | --command EXE --arg ARG ... | --parakeet [FOLDER]]
                                   run the transcriber on a 16 kHz mono WAV and merge sentences into DIR/ledger.jsonl
                                   and DIR/transcript.json. Settings: {"transcriber": {"command": EXE, "args": [...]}}
                                   or {"transcriber": {"model": "parakeet-v3", "path": FOLDER?}} (model on disk, never downloaded)
                                   with {wav} and {out} in the args, or {"transcriber": {"model": "parakeet", "path": FOLDER}} (path optional: FluidAudio's
                                   shared Parakeet v3 folder; never downloads); default ~/Library/Application Support/Telltale/settings.json
Recording starts when this command starts and ends on Ctrl-C, SIGTERM or --duration. Nothing is sent over a network.
"""
var args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else { print(usage); exit(2) }
args.removeFirst()

switch cmd {
case "devices":
    guard args.isEmpty else { print(usage); exit(2) }
    for d in audioInputs() { print("\(d.isDefault ? "*" : " ") \(d.uid)\t\(d.name)") }
case "overlay":
    guard let dir = args.first else { print(usage); exit(2) }
    var delay = mouseDrawDelayMs, out = dir + "/overlay.ass"
    var j = 1
    while j < args.count {
        guard j + 1 < args.count else { print(usage); exit(2) }
        switch args[j] {
        case "--mouse-delay-ms": guard let n = Int(args[j + 1]) else { print(usage); exit(2) }; delay = n
        case "--out": out = args[j + 1]
        default: print(usage); exit(2)
        }
        j += 2
    }
    let text = try String(contentsOfFile: dir + "/ledger.jsonl", encoding: .utf8)
    let ev = try text.split(separator: "\n").map { try JSONDecoder().decode(LedgerEvent.self, from: Data($0.utf8)) }
    let man = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dir + "/manifest.json"))) as! [String: Any]
    let v = man["video"] as! [String: Any]
    try makeASS(ev, width: v["width"] as! Int, height: v["height"] as! Int, mouseDelayMs: delay).write(toFile: out, atomically: true, encoding: .utf8)
case "transcribe":
    guard let dir = args.first else { print(usage); exit(2) }
    var wav: String?, settings = NSHomeDirectory() + "/Library/Application Support/Telltale/settings.json"
    var command: String?, targs: [String] = []
    var parakeet = false, pfolder: String?
    var j = 1
    while j < args.count {
        if args[j] == "--parakeet" {
            parakeet = true; j += 1
            if j < args.count, !args[j].hasPrefix("--") { pfolder = args[j]; j += 1 }
            continue
        }
        guard j + 1 < args.count else { print(usage); exit(2) }
        switch args[j] {
        case "--wav": wav = args[j + 1]
        case "--settings": settings = args[j + 1]
        case "--command": command = args[j + 1]
        case "--arg": targs.append(args[j + 1])
        default: print(usage); exit(2)
        }
        j += 2
    }
    guard let wav else { print(usage); exit(2) }
    do {
        if command == nil && !parakeet {
            let o = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: settings))) as? [String: Any]
            guard let t = o?["transcriber"] as? [String: Any] else { throw TranscribeError("\(settings) has no transcriber") }
            if t["model"] as? String == "parakeet" { parakeet = true; pfolder = t["path"] as? String }
            else if let c = t["command"] as? String { command = c; targs = t["args"] as? [String] ?? [] }
            else { throw TranscribeError("\(settings) has no transcriber.command or transcriber.model") }
        }
        let driver: Transcriber = parakeet
            ? ParakeetTranscriber(folder: pfolder.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) })
            : CommandTranscriber(command: command!, args: targs)
        let t0 = nowNs()
        let sentences = snapToSpeech(splitSentences(try driver.transcribe(wav: URL(fileURLWithPath: wav))),
                                     wav: try Data(contentsOf: URL(fileURLWithPath: wav)))
        warn(String(format: "transcribed %d sentences in %.1f s", sentences.count, Double(nowNs() - t0) / 1e9))
        let man = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dir + "/manifest.json"))) as! [String: Any]
        let anchor = (man["anchor"] as! [String: Any])["wall_epoch_ms"] as! NSNumber
        let clock = SessionClock(anchorEpochMs: anchor.int64Value, videoStartMs: ((man["video"] as! [String: Any])["start_offset_ms"] as! NSNumber).doubleValue)
        let text = try String(contentsOfFile: dir + "/ledger.jsonl", encoding: .utf8)
        let old = try text.split(separator: "\n").map { try JSONDecoder().decode(LedgerEvent.self, from: Data($0.utf8)) }
        try ledgerJSONL(mergeSpeech(into: old, sentences: sentences, clock: clock)).write(toFile: dir + "/ledger.jsonl", atomically: true, encoding: .utf8)
        try transcriptJSON(sentences).write(toFile: dir + "/transcript.json", atomically: true, encoding: .utf8)
    } catch { warn("transcribe failed: \(error)"); exit(1) }
case "record":
    var o = Options()
    var wanted: String?
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--out": i += 1; o.out = args[i]
        case "--duration": i += 1; o.duration = Double(args[i])
        case "--redact-text": o.redact = true
        case "--no-mic": o.mic = false
        case "--input": i += 1; guard i < args.count else { print(usage); exit(2) }; wanted = args[i]
        case "--no-screen": o.screen = false
        default: print(usage); exit(2)
        }
        i += 1
    }
    guard !o.out.isEmpty else { print(usage); exit(2) }
    do { o.input = try chooseInput(wanted, mic: o.mic, from: wanted == nil ? [] : audioInputs()) } catch { warn("\(error)"); exit(2) }
    let rec = Recorder(o)
    var stopping = false
    func requestStop() {
        guard !stopping else { return }; stopping = true
        Task { do { try await rec.stop() } catch { warn("stop failed: \(error)"); exit(1) }; exit(0) }
    }
    for sig in [SIGINT, SIGTERM] { signal(sig, SIG_IGN) }
    let sources = [SIGINT, SIGTERM].map { s -> DispatchSourceSignal in
        let d = DispatchSource.makeSignalSource(signal: s, queue: .main); d.setEventHandler { requestStop() }; d.resume(); return d
    }
    Task {
        do { try await rec.start() } catch { warn("start failed: \(error)"); exit(1) }
        guard let d = o.duration else { return }
        let from = nowNs()
        rec.durationTimer = exactTimer(after: d, queue: .main) {
            warn(String(format: "duration stop: scheduled %.3f s, fired %.3f s", d, Double(nowNs() - from) / 1e9))
            requestStop()
        }
    }
    NSApplication.shared.setActivationPolicy(.prohibited)
    // The optimised build may free a local after its last use. A freed signal source delivers nothing, and the event
    // tap does not retain `rec`.
    withExtendedLifetime((sources, rec)) { RunLoop.main.run() }
default: print(usage); exit(2)
}
