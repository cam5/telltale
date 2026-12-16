import AVFoundation
import CoreMedia

/// A PCM buffer as a sample buffer stamped with the host time of its first frame.
public func pcmSampleBuffer(_ buf: AVAudioPCMBuffer, atNs ns: UInt64) -> CMSampleBuffer? {
    var sb: CMSampleBuffer?
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(buf.format.sampleRate)),
                                    presentationTimeStamp: CMTime(value: Int64(ns), timescale: 1_000_000_000), decodeTimeStamp: .invalid)
    guard CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                               formatDescription: buf.format.formatDescription, sampleCount: CMItemCount(buf.frameLength),
                               sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sb) == noErr,
          let s = sb,
          CMSampleBufferSetDataBufferFromAudioBufferList(s, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
                                                         flags: 0, bufferList: buf.audioBufferList) == noErr else { return nil }
    return s
}

/// Appends one mic buffer to the AAC track; false = the writer did not take it.
/// `silent` (paused) writes zeros instead of skipping the buffer: AVAssetWriter packs audio samples back to back,
/// so a hole in the timestamps would move all later audio earlier than the video.
public func appendAudio(_ buf: AVAudioPCMBuffer, atNs ns: UInt64, silent: Bool, to input: AVAssetWriterInput, writer: AVAssetWriter) -> Bool {
    if silent {
        for b in UnsafeMutableAudioBufferListPointer(buf.mutableAudioBufferList) { if let p = b.mData { memset(p, 0, Int(b.mDataByteSize)) } }
    }
    guard input.isReadyForMoreMediaData, writer.status == .writing, let sb = pcmSampleBuffer(buf, atNs: ns) else { return false }
    return input.append(sb)
}
