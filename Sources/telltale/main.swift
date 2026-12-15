import Foundation
import AppKit
import TelltaleCore

let usage = """
usage: telltale record --out DIR [--duration SECONDS] [--redact-text] [--no-mic] [--no-screen]
       telltale overlay DIR        regenerate DIR/overlay.ass from DIR/ledger.jsonl
Recording starts when this command starts and ends on Ctrl-C, SIGTERM or --duration. Nothing is sent over a network.
"""
var args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else { print(usage); exit(2) }
args.removeFirst()

switch cmd {
case "overlay":
    guard let dir = args.first else { print(usage); exit(2) }
    let text = try String(contentsOfFile: dir + "/ledger.jsonl", encoding: .utf8)
    let ev = try text.split(separator: "\n").map { try JSONDecoder().decode(LedgerEvent.self, from: Data($0.utf8)) }
    let man = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dir + "/manifest.json"))) as! [String: Any]
    let v = man["video"] as! [String: Any]
    try makeASS(ev, width: v["width"] as! Int, height: v["height"] as! Int).write(toFile: dir + "/overlay.ass", atomically: true, encoding: .utf8)
case "record":
    var o = Options()
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--out": i += 1; o.out = args[i]
        case "--duration": i += 1; o.duration = Double(args[i])
        case "--redact-text": o.redact = true
        case "--no-mic": o.mic = false
        case "--no-screen": o.screen = false
        default: print(usage); exit(2)
        }
        i += 1
    }
    guard !o.out.isEmpty else { print(usage); exit(2) }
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
    _ = sources
    Task {
        do { try await rec.start() } catch { warn("start failed: \(error)"); exit(1) }
        if let d = o.duration { try? await Task.sleep(nanoseconds: UInt64(d * 1e9)); requestStop() }
    }
    NSApplication.shared.setActivationPolicy(.prohibited)
    RunLoop.main.run()
default: print(usage); exit(2)
}
