import Testing
import AVFoundation
import CoreVideo
@testable import TelltaleCore

/// A screen frame as ScreenCaptureKit would hand it over, stamped at `ns`.
func screenFrame(_ ns: UInt64, grey: UInt8) -> CMSampleBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    memset(CVPixelBufferGetBaseAddress(pb!)!, Int32(grey), CVPixelBufferGetDataSize(pb!))
    CVPixelBufferUnlockBaseAddress(pb!, [])
    var format: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb!, formatDescriptionOut: &format)
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: Int64(ns), timescale: 1_000_000_000), decodeTimeStamp: .invalid)
    var sb: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb!, formatDescription: format!, sampleTiming: &timing, sampleBufferOut: &sb)
    return sb!
}

/// Presentation times (seconds) of every picture in the file.
func pictureTimes(_ asset: AVURLAsset) async throws -> [Double] {
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(out); try #require(reader.startReading())
    var t: [Double] = []
    while let sb = out.copyNextSampleBuffer() { if sb.numSamples > 0 { t.append(sb.outputPresentationTimeStamp.seconds) } }
    return t.sorted()
}

/// A still screen for most of 10 s, next to a mic that stops 60 ms before the stop: the video has a picture at least
/// every frame, ends where the audio ends, and the length the manifest would give is the file's.
@Test func stillScreenIsFilledAndVideoEndsWithTheAudio() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-video-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: url) }
    let (w, a) = try toneWriter(url)
    let v = AVAssetWriterInput(mediaType: .video, outputSettings: VideoTrack.settings(width: 320, height: 240))
    v.expectsMediaDataInRealTime = true; w.add(v)
    w.movieTimeScale = 1000
    try #require(w.startWriting())
    let track = VideoTrack(input: v, writer: w)
    let base: UInt64 = 1_000_000_000_000, ms: UInt64 = 1_000_000
    w.startSession(atSourceTime: CMTime(value: Int64(base), timescale: 1_000_000_000))

    let screen: [UInt64: UInt8] = [0: 0, 3200: 255, 3230: 0, 5000: 128]   // ms: the screen changes four times
    var audioEnd = base
    for t in stride(from: UInt64(0), to: 10_000, by: 10) {                // host time passing, 10 ms at a time
        while !v.isReadyForMoreMediaData || !a.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        if t % 100 == 0 && t < 9_900 {
            #expect(appendAudio(tone(440), atNs: base + t * ms, silent: false, to: a, writer: w))
            audioEnd = base + (t + 100) * ms
        }
        if let grey = screen[t] { track.add(screenFrame(base + t * ms, grey: grey)) }
        track.tick(nowNs: base + t * ms)
    }
    let end = sessionEndNs(stopNs: base + 9_960 * ms, audioEndNs: audioEnd, audioEndedEarly: false)
    track.close(atNs: end)
    v.markAsFinished(); a.markAsFinished(); await w.finishWriting()
    try #require(w.status == .completed)

    let asset = AVURLAsset(url: url)
    let video = try await #require(asset.loadTracks(withMediaType: .video).first).load(.timeRange)
    let audio = try await #require(asset.loadTracks(withMediaType: .audio).first).load(.timeRange)
    let durationMs = Double(end - base) / 1e6          // manifest.video.duration_ms
    #expect(durationMs == 9_900)
    #expect(abs(video.duration.seconds * 1000 - durationMs) <= 2)
    #expect(abs(video.end.seconds - audio.end.seconds) <= 1.0 / 30)

    let times = try await pictureTimes(asset)
    #expect(times.count == track.frames && track.notReady == 0)
    #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 <= 1.0 / 30 + 0.002 })
    #expect(video.end.seconds - times.last! <= 1.0 / 30 + 0.002)
    #expect(times.contains { abs($0 - 3.2) < 0.001 } && times.contains { abs($0 - 5.0) < 0.001 })   // real frames keep their time
}

@Test func sessionEndsWithTheAudioUnlessItGaveOut() {
    #expect(sessionEndNs(stopNs: 900, audioEndNs: 850, audioEndedEarly: false) == 850)
    #expect(sessionEndNs(stopNs: 900, audioEndNs: 100, audioEndedEarly: true) == 900)
    #expect(sessionEndNs(stopNs: 900, audioEndNs: 0, audioEndedEarly: false) == 900)
}

/// The writer refuses pictures for a while, then a change arrives: the change is never shown before it happened.
@Test func aBusyWriterNeverShowsAScreenChangeEarly() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-busy-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: url) }
    let w = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let v = AVAssetWriterInput(mediaType: .video, outputSettings: VideoTrack.settings(width: 320, height: 240))
    v.expectsMediaDataInRealTime = true; w.add(v)
    try #require(w.startWriting())
    var busy = false
    let track = VideoTrack(input: v, writer: w, ready: { !busy && v.isReadyForMoreMediaData })
    let base: UInt64 = 1_000_000_000_000, ms: UInt64 = 1_000_000
    w.startSession(atSourceTime: CMTime(value: Int64(base), timescale: 1_000_000_000))
    for t in stride(from: UInt64(0), to: 2_000, by: 10) {
        while !v.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        busy = (500..<1_100).contains(t)
        if t == 0 { track.add(screenFrame(base, grey: 0)) }
        if t == 1_000 { track.add(screenFrame(base + 1_000 * ms, grey: 255)) }   // refused: the writer is busy
        track.tick(nowNs: base + t * ms)
    }
    track.close(atNs: base + 2_000 * ms)
    v.markAsFinished(); await w.finishWriting()
    try #require(w.status == .completed)
    #expect(track.notReady == 1)

    let asset = AVURLAsset(url: url)
    let reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: try #require(try await asset.loadTracks(withMediaType: .video).first),
                                       outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(out); try #require(reader.startReading())
    var firstWhite: Double?
    while let sb = out.copyNextSampleBuffer() {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        let green = CVPixelBufferGetBaseAddress(pb)!.load(fromByteOffset: 1, as: UInt8.self)
        CVPixelBufferUnlockBaseAddress(pb, .readOnly)
        if green > 128 { firstWhite = min(firstWhite ?? .infinity, sb.presentationTimeStamp.seconds) }
    }
    let white = try #require(firstWhite)
    #expect(white >= 0.999 && white <= 1.15, "first white picture at \(white) s")
}
