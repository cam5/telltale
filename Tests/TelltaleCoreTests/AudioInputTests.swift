import Testing
import AVFoundation
@testable import TelltaleCore

private let builtIn = AudioInputDevice(id: 10, uid: "BuiltIn", name: "Built-in Microphone", isDefault: true)
private let camA = AudioInputDevice(id: 11, uid: "usb:a", name: "Webcam", isDefault: false)
private let camB = AudioInputDevice(id: 12, uid: "usb:b", name: "Webcam", isDefault: false)
// A device whose name is another device's UID.
private let odd = AudioInputDevice(id: 13, uid: "virtual", name: "BuiltIn", isDefault: false)
private let all = [odd, builtIn, camA, camB]

private func message(_ wanted: String, mic: Bool = true) -> String? {
    do { _ = try chooseInput(wanted, mic: mic, from: all); return nil } catch { return "\(error)" }
}

@Test func anInputIsChosenByUIDThenByName() throws {
    #expect(try chooseInput("usb:b", mic: true, from: all) == camB)
    #expect(try chooseInput("Built-in Microphone", mic: true, from: all) == builtIn)
    #expect(try chooseInput("BuiltIn", mic: true, from: all) == builtIn)      // the UID wins over odd's name
    #expect(try chooseInput(nil, mic: true, from: all) == nil)
    #expect(try chooseInput(nil, mic: false, from: []) == nil)
}

@Test func anInputThatCannotBeChosenSaysWhy() {
    #expect(message("Nope") == "no audio input has the UID or name \"Nope\"; `telltale devices` lists them")
    #expect(message("webcam") != nil)                                        // names match exactly
    #expect(message("Webcam") == "2 audio inputs are named \"Webcam\"; use one of these UIDs: usb:a, usb:b")
    #expect(message("usb:a", mic: false) == "--input cannot be used with --no-mic")
}

@Test func aChosenInputThatGoesIsLostNotReplaced() {
    #expect(chosenInput(camA, engineDevice: 11, connected: all) == .inUse)
    #expect(chosenInput(camA, engineDevice: 10, connected: all) == .moved)   // the engine fell back to the default
    #expect(chosenInput(camA, engineDevice: 10, connected: [builtIn, camB]) == .lost)    // same name, another device
    #expect(chosenInput(camA, engineDevice: 11, connected: [builtIn]) == .lost)
    var back = camA; back.id = 20                                            // unplugged and plugged in again
    #expect(chosenInput(camA, engineDevice: 11, connected: [builtIn, back]) == .lost)
    var other = builtIn; other.isDefault = false
    var nowDefault = camB; nowDefault.isDefault = true                       // a new system default changes nothing
    #expect(chosenInput(camA, engineDevice: 11, connected: [other, camA, nowDefault]) == .inUse)
}

/// What a lost mic leaves behind: the audio input gets no more buffers and is not finished until the stop.
@Test func videoGoesOnAfterTheAudioStops() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("telltale-lost-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: url) }
    let (w, a) = try toneWriter(url)
    let v = AVAssetWriterInput(mediaType: .video, outputSettings: VideoTrack.settings(width: 320, height: 240))
    v.expectsMediaDataInRealTime = true; w.add(v)
    w.movieTimeScale = 1000
    try #require(w.startWriting())
    let track = VideoTrack(input: v, writer: w)
    let base: UInt64 = 1_000_000_000_000, ms: UInt64 = 1_000_000
    w.startSession(atSourceTime: CMTime(value: Int64(base), timescale: 1_000_000_000))
    track.add(screenFrame(base, grey: 0))
    for t in stride(from: UInt64(0), to: 10_000, by: 10) {
        while !v.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        if t % 100 == 0 && t < 2_000 { #expect(appendAudio(tone(440), atNs: base + t * ms, silent: false, to: a, writer: w)) }
        track.tick(nowNs: base + t * ms)
    }
    track.close(atNs: sessionEndNs(stopNs: base + 10_000 * ms, audioEndNs: base + 2_000 * ms, audioEndedEarly: true))
    v.markAsFinished(); a.markAsFinished(); await w.finishWriting()
    try #require(w.status == .completed)
    let asset = AVURLAsset(url: url)
    let video = try await #require(asset.loadTracks(withMediaType: .video).first).load(.timeRange)
    let audio = try await #require(asset.loadTracks(withMediaType: .audio).first).load(.timeRange)
    #expect(abs(video.duration.seconds - 10) < 0.05 && abs(audio.duration.seconds - 2) < 0.1)
    print("audio stopped at 2 s: video \(video.duration.seconds) s, audio \(audio.duration.seconds) s, frames \(track.frames), not ready \(track.notReady)")
}

@Test func anOpenMenuRefreshesOnlyWhenTheInputsDiffer() {
    let a = AudioInputDevice(id: 1, uid: "a", name: "A", isDefault: true)
    let b = AudioInputDevice(id: 2, uid: "b", name: "B", isDefault: false)
    #expect(shouldRefreshInputs(menuOpen: true, shown: [a, b], now: [a]))
    #expect(!shouldRefreshInputs(menuOpen: true, shown: [a, b], now: [a, b]))
    #expect(!shouldRefreshInputs(menuOpen: false, shown: [a, b], now: [a]))
}
