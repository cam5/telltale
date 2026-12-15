import Testing
import AVFoundation
@testable import TelltaleCore

let toneRate = 48000.0
let toneFormat = AVAudioFormat(standardFormatWithSampleRate: toneRate, channels: 1)!

/// 100 ms of a sine at `hz`.
func tone(_ hz: Float) -> AVAudioPCMBuffer {
    let b = AVAudioPCMBuffer(pcmFormat: toneFormat, frameCapacity: 4800)!; b.frameLength = 4800
    for i in 0..<4800 { b.floatChannelData![0][i] = 0.3 * sin(2 * .pi * hz * Float(i) / Float(toneRate)) }
    return b
}
func toneWriter(_ url: URL) throws -> (AVAssetWriter, AVAssetWriterInput) {
    let w = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: toneRate,
                                                                   AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000])
    a.expectsMediaDataInRealTime = true; w.add(a)
    return (w, a)
}

/// 15 s of host time, paused from 5 s to 10 s: what comes after the pause must stay at 10 s in the file.
@Test func pausedAudioIsSilenceAndLaterAudioDoesNotMove() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-pause-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: url) }
    let (w, a) = try toneWriter(url)
    try #require(w.startWriting())
    let base: UInt64 = 1_000_000_000_000
    w.startSession(atSourceTime: CMTime(value: Int64(base), timescale: 1_000_000_000))
    for i in 0..<150 {
        while !a.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        #expect(appendAudio(tone(i < 100 ? 440 : 880), atNs: base + UInt64(i) * 100_000_000, silent: (50..<100).contains(i), to: a, writer: w))
    }
    a.markAsFinished(); await w.finishWriting()
    try #require(w.status == .completed)

    let asset = AVURLAsset(url: url)
    let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
    let reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
                                                                      AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false])
    reader.add(out); try #require(reader.startReading())
    var pcm: [Float] = []
    while let sb = out.copyNextSampleBuffer() {
        guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
        var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: chunk.count * 4, destination: &chunk)
        pcm += chunk
    }
    #expect(abs(Double(pcm.count) / toneRate - 15) < 0.1)
    func window(_ s: Double) -> ArraySlice<Float> { pcm[Int(s * toneRate)..<Int((s + 0.5) * toneRate)] }
    func peak(_ s: Double) -> Float { window(s).reduce(0) { max($0, abs($1)) } }
    func crossingsPerSecond(_ s: Double) -> Int { let x = Array(window(s)); return (1..<x.count).filter { (x[$0] < 0) != (x[$0 - 1] < 0) }.count * 2 }
    #expect(peak(2) > 0.2 && peak(7) < 0.01 && peak(9) < 0.01)
    #expect(abs(crossingsPerSecond(10.2) - 1760) < 40)   // the 880 Hz tone is where it was recorded
}

@Test func audioTheWriterDoesNotTakeIsReported() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-closed-\(UUID().uuidString).mp4")
    let (w, a) = try toneWriter(url)   // never started
    #expect(!appendAudio(tone(440), atNs: 1, silent: false, to: a, writer: w))
}
