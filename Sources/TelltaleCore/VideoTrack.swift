import AVFoundation
import CoreMedia

/// The H.264 track, never more than one 30 fps frame without a picture. ScreenCaptureKit sends a frame only when the
/// screen changes, and mpv and VLC redraw subtitles only when the video has a new picture, so on a still screen the
/// overlay appears and clears seconds late, or never (measured in docs/m1-report.md). The last frame is repeated.
/// Not thread safe: the caller serialises. Times are host-clock nanoseconds.
public final class VideoTrack {
    public static let stepNs: Int64 = 33_333_333
    /// Live repeats stay this far behind the clock, so a changed frame still on its way is not behind them.
    public static let lagNs: Int64 = 100_000_000
    private static let slackNs: Int64 = 1_000_000

    /// H.264 settings for the screen track. Keyframes are spaced by time: by the encoder's frame count, a still screen
    /// at 30 fps got one about every second, and they were over 90% of the file (docs/m1-report.md).
    public static func settings(width: Int, height: Int) -> [String: Any] {
        [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
         AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000, AVVideoMaxKeyFrameIntervalDurationKey: 10,
                                           AVVideoMaxKeyFrameIntervalKey: 300]]
    }

    private let input: AVAssetWriterInput, writer: AVAssetWriter
    private var last: CMSampleBuffer?        // the newest screen content, appended or not
    private var sinceNs: Int64 = 0           // when it came on screen: it is never shown before this
    private let ready: () -> Bool
    private var lastNs: Int64 = 0            // presentation time of the last picture appended
    public private(set) var frames = 0       // pictures in the file, repeats included
    public private(set) var notReady = 0     // screen frames the writer did not take

    public init(input: AVAssetWriterInput, writer: AVAssetWriter, ready: (() -> Bool)? = nil) {
        self.input = input; self.writer = writer
        self.ready = ready ?? { input.isReadyForMoreMediaData }
    }

    /// A frame from the screen. The gap before it is filled with the previous one.
    public func add(_ sb: CMSampleBuffer) {
        var ns = CMTimeConvertScale(sb.presentationTimeStamp, timescale: 1_000_000_000, method: .default).value
        fill(before: ns, waitingMs: 20)
        last = sb; sinceNs = ns
        var out: CMSampleBuffer? = sb
        if frames > 0, ns <= lastNs { ns = lastNs + Self.slackNs; out = retimed(sb, ns) }   // it arrived after a repeat
        wait(upToMs: 20)     // the repeats just appended may have filled the encoder's queue
        if let out, append(out, ns) { return }
        notReady += 1
    }

    /// Called about once a frame while recording.
    public func tick(nowNs: UInt64) { fill(before: Int64(nowNs) - Self.lagNs) }

    /// Repeats the last frame up to `endNs` and ends the writer's session there, so the track ends there too.
    public func close(atNs endNs: UInt64) {
        let end = Int64(endNs)
        fill(before: end, waitingMs: 1000)
        writer.endSession(atSourceTime: CMTime(value: end, timescale: 1_000_000_000))
    }

    private func fill(before ns: Int64, waitingMs: Int = 0) {
        var left = waitingMs
        while let l = last, frames > 0, writer.status == .writing {
            // A frame the writer was too busy for is appended here later, at its own time, not earlier.
            let t = max(lastNs + Self.stepNs, sinceNs)
            guard t + Self.slackNs < ns else { return }
            left -= wait(upToMs: left)
            guard ready(), let copy = retimed(l, t), append(copy, t) else { return }
        }
    }

    @discardableResult
    private func wait(upToMs ms: Int) -> Int {
        var waited = 0
        while !ready(), waited < ms { waited += 1; Thread.sleep(forTimeInterval: 0.001) }
        return waited
    }

    private func append(_ sb: CMSampleBuffer, _ ns: Int64) -> Bool {
        guard ready(), writer.status == .writing, input.append(sb) else { return false }
        lastNs = ns; frames += 1
        return true
    }

    private func retimed(_ sb: CMSampleBuffer, _ ns: Int64) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(duration: CMTime(value: Self.stepNs, timescale: 1_000_000_000),
                                        presentationTimeStamp: CMTime(value: ns, timescale: 1_000_000_000), decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sb, sampleTimingEntryCount: 1,
                                              sampleTimingArray: &timing, sampleBufferOut: &out)
        return out
    }
}

/// Where the session ends: where the audio ends, or at the stop when there is no audio or it gave out early
/// (the screen recorded after a dead mic is kept).
public func sessionEndNs(stopNs: UInt64, audioEndNs: UInt64, audioEndedEarly: Bool) -> UInt64 {
    audioEndNs == 0 || audioEndedEarly ? stopNs : audioEndNs
}
