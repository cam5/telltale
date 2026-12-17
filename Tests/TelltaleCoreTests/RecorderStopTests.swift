import Testing
import AVFoundation
@testable import TelltaleRecorder
import TelltaleCore

private func recorder(mic: Bool, chosen: Bool) -> Recorder {
    var o = Options(); o.mic = mic; o.screen = false
    if chosen { o.input = AudioInputDevice(id: 10, uid: "BuiltIn", name: "Built-in Microphone", isDefault: true) }
    return Recorder(o)
}
/// A running engine with no hardware: manual rendering needs no input device, so the test works with the lid closed.
private func runningEngine(_ r: Recorder) throws {
    let f = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    try r.engine.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 4096)
    try r.engine.start()
    #expect(r.engine.isRunning)
}

@Test func stopEndsTheEngineAfterFormatChanged() throws {
    let r = try { let r = recorder(mic: true, chosen: true); try runningEngine(r); return r }()
    r.aDead = true   // what configChanged sets with `format_changed`; the engine was left running
    r.stopAudioEngine()
    #expect(!r.engine.isRunning)
}
@Test func stopEndsTheEngineOnTheDefaultInput() throws {
    let r = try { let r = recorder(mic: true, chosen: false); try runningEngine(r); return r }()
    r.stopAudioEngine()
    #expect(!r.engine.isRunning)
}
@Test func stopLeavesTheEngineAloneWithoutAMic() throws {
    let r = try { let r = recorder(mic: false, chosen: false); try runningEngine(r); return r }()
    r.stopAudioEngine()
    #expect(r.engine.isRunning)
    r.engine.stop()
}
