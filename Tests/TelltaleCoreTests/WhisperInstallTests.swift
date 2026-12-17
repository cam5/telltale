import Testing
import Foundation
import CryptoKit
import AVFoundation
import CoreMedia
@testable import TelltaleCore

/// A model whose "download" is a local file: the installer's size and checksum steps are the real ones.
private func fixture(_ bytes: Data, claim: Data? = nil) throws -> (WhisperModel, URL, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let src = root.appendingPathComponent("src.bin"); try bytes.write(to: src)
    let want = claim ?? bytes
    let m = WhisperModel(id: "t", title: "t", fileName: "ggml-t.bin", url: src, bytes: Int64(want.count),
                         sha256: SHA256.hash(data: want).map { String(format: "%02x", $0) }.joined())
    return (m, root.appendingPathComponent("models"), root)
}

@Test func installsAVerifiedFileAndReportsProgress() async throws {
    let data = Data((0..<300_000).map { UInt8($0 % 251) })
    let (m, folder, root) = try fixture(data); defer { try? FileManager.default.removeItem(at: root) }
    #expect(!m.isInstalled(in: folder))
    try await ModelInstaller(model: m, folder: folder).install()
    #expect(m.isInstalled(in: folder))
    #expect(try Data(contentsOf: m.path(in: folder)) == data)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["ggml-t.bin"])   // no .part left
}

@Test func alteredFileIsDeletedAndNotInstalled() async throws {
    let good = Data((0..<300_000).map { UInt8($0 % 251) })
    var bad = good; bad[1234] ^= 0xFF                      // same size, one byte different
    let (m, folder, root) = try fixture(bad, claim: good); defer { try? FileManager.default.removeItem(at: root) }
    do { try await ModelInstaller(model: m, folder: folder).install(); Issue.record("a corrupt file was accepted") }
    catch let e as InstallError { guard case .checksum = e else { Issue.record("wrong error \(e)"); return } }
    #expect(!m.isInstalled(in: folder))
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)   // file and .part deleted
}

@Test func truncatedFileIsDeleted() async throws {
    let good = Data(repeating: 7, count: 100_000)
    let (m, folder, root) = try fixture(good.prefix(60_000), claim: good); defer { try? FileManager.default.removeItem(at: root) }
    do { try await ModelInstaller(model: m, folder: folder).install(); Issue.record("accepted") }
    catch let e as InstallError { guard case .size = e else { Issue.record("wrong error \(e)"); return } }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
}

@Test func missingSourceFailsAndRetrySucceeds() async throws {
    let data = Data(repeating: 1, count: 50_000)
    let (m, folder, root) = try fixture(data); defer { try? FileManager.default.removeItem(at: root) }
    var gone = m; gone.url = root.appendingPathComponent("nope.bin")
    do { try await ModelInstaller(model: gone, folder: folder).install(); Issue.record("accepted") }
    catch let e as InstallError { guard case .download = e else { Issue.record("wrong error \(e)"); return } }
    #expect(!m.isInstalled(in: folder))
    try await ModelInstaller(model: m, folder: folder).install()      // Retry
    #expect(m.isInstalled(in: folder))
}

@Test func pinnedModelsAreWellFormed() {
    for m in WhisperModel.all {
        #expect(m.sha256.count == 64 && m.sha256.allSatisfy(\.isHexDigit))
        #expect(m.url.scheme == "https" && m.url.lastPathComponent == m.fileName)
    }
    #expect(WhisperModel.all.first == .small)
}

@Test func transcriberNeedsToolsAndModel() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-test-\(UUID().uuidString)")
    let res = root.appendingPathComponent("res"), models = root.appendingPathComponent("models")
    try FileManager.default.createDirectory(at: res, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(installedTranscriber(resources: res, models: models) == nil)
    let cli = res.appendingPathComponent("whisper-cli"); try Data("#!/bin/sh\n".utf8).write(to: cli)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
    try Data().write(to: res.appendingPathComponent("ggml-silero-v5.1.2.bin"))
    #expect(installedTranscriber(resources: res, models: models) == nil)      // still no model
    try Data(count: Int(WhisperModel.base.bytes)).write(to: WhisperModel.base.path(in: models))
    let t = try #require(installedTranscriber(resources: res, models: models))
    #expect(t.args.contains(WhisperModel.base.path(in: models).path) && t.args.contains("{wav}") && t.args.contains("--vad"))
}

@Test func wavFileHasAValidHeader() throws {
    let w = wavFile(pcm16: Data(count: 32000))
    #expect(w.count == 44 + 32000)
    #expect(pcm16Mono16k(w)?.count == 16000)
}

private struct OneSegment: Transcriber { func transcribe(wav: URL) throws -> [Segment] { [Segment(start: 100, end: 900, text: "Hello there. Second one.")] } }

/// A bundle with a 3 s AAC video.mp4 (48 kHz tone), an empty ledger and a manifest: the app's path after Stop.
@Test func bundleGetsATranscriptFromItsMp4() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-bundle-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let (w, a) = try toneWriter(dir.appendingPathComponent("video.mp4"))
    try #require(w.startWriting())
    let base: UInt64 = 1_000_000_000_000
    w.startSession(atSourceTime: CMTime(value: Int64(base), timescale: 1_000_000_000))
    for i in 0..<30 {
        while !a.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        #expect(appendAudio(tone(440), atNs: base + UInt64(i) * 100_000_000, silent: false, to: a, writer: w))
    }
    a.markAsFinished(); await w.finishWriting()
    try #require(w.status == .completed)
    let wav = dir.appendingPathComponent("x.wav")
    try await extractWav16k(from: dir.appendingPathComponent("video.mp4"), to: wav)
    let pcm = try #require(pcm16Mono16k(Data(contentsOf: wav)))
    #expect(abs(Double(pcm.count) / 16000 - 3) < 0.1)
    #expect(pcm.map(abs).max()! > 0.2)
    try Data().write(to: dir.appendingPathComponent("ledger.jsonl"))
    try Data(#"{"anchor":{"wall_epoch_ms":1800000000000},"video":{"start_offset_ms":0}}"#.utf8).write(to: dir.appendingPathComponent("manifest.json"))
    let n = try await transcribeBundle(dir, driver: OneSegment())
    #expect(n == 2)
    #expect(try String(contentsOf: dir.appendingPathComponent("transcript.json"), encoding: .utf8).contains("Second one."))
    #expect(try String(contentsOf: dir.appendingPathComponent("ledger.jsonl"), encoding: .utf8).contains("speech.segment"))
}

@Test func transcriberChoiceUsesTheOnlyOneAvailable() {
    #expect(resolveTranscriber(stored: nil, whisper: false, parakeet: false) == nil)
    #expect(resolveTranscriber(stored: .parakeet, whisper: false, parakeet: false) == nil)
    #expect(resolveTranscriber(stored: nil, whisper: true, parakeet: false) == .whisper)
    #expect(resolveTranscriber(stored: .parakeet, whisper: true, parakeet: false) == .whisper)   // stored one is gone
    #expect(resolveTranscriber(stored: nil, whisper: false, parakeet: true) == .parakeet)
    #expect(resolveTranscriber(stored: .whisper, whisper: false, parakeet: true) == .parakeet)
    #expect(resolveTranscriber(stored: .parakeet, whisper: true, parakeet: true) == .parakeet)
    #expect(resolveTranscriber(stored: .whisper, whisper: true, parakeet: true) == .whisper)
    #expect(resolveTranscriber(stored: nil, whisper: true, parakeet: true) == .whisper)
}

@Test func parakeetFolderNeedsItsModelFiles() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(!parakeetFolderReady(dir))
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    #expect(!parakeetFolderReady(dir))
    for n in ["Encoder.mlmodelc", "Decoder.mlmodelc", "Preprocessor.mlmodelc", "JointDecisionv3.mlmodelc"] {
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(n), withIntermediateDirectories: true)
    }
    #expect(!parakeetFolderReady(dir))      // vocab missing
    try Data().write(to: dir.appendingPathComponent("parakeet_v3_vocab.json"))
    #expect(parakeetFolderReady(dir))
}

@Test func parakeetProblemIsPlainAndScanLooksOnlyInTheGivenFolder() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("telltale-test-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let models = root.appendingPathComponent("Models"), other = root.appendingPathComponent("elsewhere")
    #expect(parakeetFolderProblem(models)?.hasPrefix("There is no folder") == true)
    #expect(scanForParakeet(in: models) == nil)
    func fill(_ d: URL) throws {
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        for n in ["Encoder.mlmodelc", "Decoder.mlmodelc", "Preprocessor.mlmodelc", "JointDecisionv3.mlmodelc"] { try fm.createDirectory(at: d.appendingPathComponent(n), withIntermediateDirectories: true) }
        try Data().write(to: d.appendingPathComponent("parakeet_v3_vocab.json"))
    }
    try fill(other)                                         // a model outside the folder is not found
    try fm.createDirectory(at: models.appendingPathComponent("junk"), withIntermediateDirectories: true)
    #expect(scanForParakeet(in: models) == nil)
    #expect(parakeetFolderProblem(models.appendingPathComponent("junk"))?.contains("Encoder.mlmodelc") == true)
    #expect(parakeetFolderProblem(other) == nil)
    let hit = models.appendingPathComponent("parakeet-tdt-0.6b-v3")
    try fill(hit)
    #expect(scanForParakeet(in: models)?.lastPathComponent == "parakeet-tdt-0.6b-v3")
}
