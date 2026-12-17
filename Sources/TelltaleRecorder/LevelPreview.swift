import AVFoundation
import TelltaleCore

/// The meter before a recording: the mic is open only between `start()` and `stop()`, and nothing is written anywhere.
/// During a recording the meter reads `Recorder.level` instead.
public final class LevelPreview {
    let engine = AVAudioEngine()
    public let level = LevelTracker()
    var running = false
    public init() {}

    /// `device` nil: the system default.
    public func start(_ device: AudioInputDevice?) throws {
        guard !running else { return }
        level.reset()
        if let device { try engine.inputNode.auAudioUnit.setDeviceID(device.id) }
        let f = device == nil ? engine.inputNode.outputFormat(forBus: 0) : engine.inputNode.inputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw Err("no audio input device") }
        let tracker = level
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: f) { buf, _ in
            guard let ch = buf.floatChannelData, buf.frameLength > 0 else { return }
            tracker.add(peak: peakSample(ch[0], count: Int(buf.frameLength)), seconds: Double(buf.frameLength) / buf.format.sampleRate)
        }
        do { try engine.start() } catch { engine.inputNode.removeTap(onBus: 0); throw error }
        running = true
    }
    public func stop() {
        guard running else { return }
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        running = false; level.reset()
    }
}
