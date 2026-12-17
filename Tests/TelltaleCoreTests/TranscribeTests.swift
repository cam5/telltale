import Testing
import Foundation
@testable import TelltaleCore

let whisperJSON = #"{"transcription":[{"timestamps":{"from":"00:00:00,000","to":"00:00:02,000"},"offsets":{"from":0,"to":2000},"text":" Hello there."},{"timestamps":{},"offsets":{"from":3000,"to":4500},"text":" Second one."}]}"#

@Test func parsesWhisperCppJSON() throws {
    #expect(try parseTranscript(whisperJSON) == [Segment(start: 0, end: 2000, text: " Hello there."), Segment(start: 3000, end: 4500, text: " Second one.")])
}

@Test func parsesTelltaleJSONWithWords() throws {
    let s = try parseTranscript(#"{"segments":[{"start":1.5,"end":2.25,"text":"Hi.","words":[{"start":1.5,"end":2.25,"text":"Hi."}]}]}"#)
    #expect(s == [Segment(start: 1500, end: 2250, text: "Hi.", words: [Segment(start: 1500, end: 2250, text: "Hi.")])])
    #expect(try parseTranscript(#"[{"start":0,"end":1,"text":"A."}]"#).count == 1)
}

@Test func parsesSRTAndVTT() throws {
    let srt = "1\n00:00:01,000 --> 00:00:02,500\nHello\nthere.\n\n2\n00:01:00,250 --> 00:01:01,000\nBye.\n"
    #expect(try parseTranscript(srt) == [Segment(start: 1000, end: 2500, text: "Hello there."), Segment(start: 60250, end: 61000, text: "Bye.")])
    let vtt = "WEBVTT\n\n00:01.000 --> 00:02.000 align:start\nShort.\n\n01:00:00.500 --> 01:00:01.000\nLong.\n"
    #expect(try parseTranscript(vtt) == [Segment(start: 1000, end: 2000, text: "Short."), Segment(start: 3_600_500, end: 3_601_000, text: "Long.")])
}

@Test func rejectsText() { #expect(throws: TranscribeError.self) { try parseTranscript("nothing here") } }

@Test func splitsOneSegmentIntoSentencesByCharacterShare() {
    let s = splitSentences([Segment(start: 0, end: 1000, text: "Aaaa. Bbbb? Cccc!")])
    #expect(s.map(\.text) == ["Aaaa.", "Bbbb?", "Cccc!"])
    #expect(s[0].start == 0 && s[2].end == 1000 && s[1].start > s[0].end - 1)
}

@Test func joinsSegmentsThatStopMidSentence() {
    let s = splitSentences([Segment(start: 0, end: 1000, text: "This runs"), Segment(start: 1200, end: 2000, text: "on and ends. Next one")])
    #expect(s.map(\.text) == ["This runs on and ends.", "Next one"])
    #expect(s[0].start == 0 && s[0].end > 1200 && s[1].end == 2000)
}

@Test func wordsGiveSplitTimes() {
    let seg = Segment(start: 0, end: 5000, text: "One. Two.", words: [Segment(start: 0, end: 500, text: "One."), Segment(start: 4000, end: 5000, text: "Two.")])
    let s = splitSentences([seg])
    #expect(s == [Segment(start: 0, end: 500, text: "One."), Segment(start: 4000, end: 5000, text: "Two.")])
}

@Test func decimalsAndAbbreviatedNumbersDoNotSplit() {
    #expect(splitSentences([Segment(start: 0, end: 1000, text: "It costs 3.50 now.")]).count == 1)
}

@Test func mergesSpeechIntoLedgerInOrderWithEpoch() {
    let c = SessionClock(anchorEpochMs: 1_800_000_000_000, videoStartMs: 100)
    let click = LedgerEvent(t_epoch_ms: 1_800_000_001_100, t_video_ms: 1000, type: "mouse.click", pos: Point(x: 1, y: 1))
    let l = mergeSpeech(into: [click], sentences: [Segment(start: 500, end: 900, text: "Hi."), Segment(start: 1000, end: 1500, text: "Yo.")], clock: c)
    #expect(l.map(\.type) == ["speech.segment", "mouse.click", "speech.segment"])
    #expect(l[0].t_epoch_ms == 1_800_000_000_600 && l[0].duration_ms == 400 && l[0].text == "Hi.")
    #expect(l[2].t_epoch_ms == click.t_epoch_ms)   // same video time as the click: epoch agrees with the click's
    // running it twice does not duplicate speech
    #expect(mergeSpeech(into: l, sentences: [], clock: c).count == 1)
}

@Test func commandDriverReadsStdoutAndOutFile() throws {
    let wav = URL(fileURLWithPath: "/tmp/x.wav")
    #expect(try CommandTranscriber(command: "/bin/echo", args: [#"[{"start":0,"end":1,"text":"A."}]"#]).transcribe(wav: wav).count == 1)
    let sh = #"printf '1\n00:00:00,000 --> 00:00:01,000\nA.\n' > "$1.srt""#
    #expect(try CommandTranscriber(command: "/bin/sh", args: ["-c", sh, "sh", "{out}"]).transcribe(wav: wav) == [Segment(start: 0, end: 1000, text: "A.")])
    #expect(throws: TranscribeError.self) { try CommandTranscriber(command: "/usr/bin/false", args: []).transcribe(wav: wav) }
}

@Test func snapMovesEdgesInwardToVoicedAudioOnly() {
    // 3 s of 16 kHz mono: silence, a 1 s tone from 1.0 s to 2.0 s, silence.
    var pcm = [Int16](repeating: 0, count: 48000)
    for i in 16000..<32000 { pcm[i] = Int16(8000 * sin(Double(i) * 0.3)) }
    var wav = Data("RIFF".utf8); func le(_ v: Int, _ n: Int) -> Data { Data((0..<n).map { UInt8((v >> (8 * $0)) & 255) }) }
    wav += le(36 + pcm.count * 2, 4) + Data("WAVEfmt ".utf8) + le(16, 4) + le(1, 2) + le(1, 2) + le(16000, 4) + le(32000, 4) + le(2, 2) + le(16, 2)
    wav += Data("data".utf8) + le(pcm.count * 2, 4) + pcm.withUnsafeBufferPointer { Data(buffer: $0) }
    let s = snapToSpeech([Segment(start: 500, end: 2800, text: "A."), Segment(start: 1200, end: 1500, text: "B.")], wav: wav)
    #expect(abs(s[0].start - 1000) <= 10 && abs(s[0].end - 2000) <= 10)
    #expect(s[1].start == 1200 && s[1].end == 1500)   // already inside voiced audio: unchanged
    #expect(snapToSpeech([Segment(start: 0, end: 100, text: "x")], wav: Data("junk".utf8)) == [Segment(start: 0, end: 100, text: "x")])
}

// MARK: Parakeet driver (TEL-22)

import FluidAudio
@testable import TelltaleParakeet

private func tok(_ t: String, _ s: Double, _ e: Double) -> TokenTiming { TokenTiming(token: t, tokenId: 0, startTime: s, endTime: e, confidence: 1) }

@Test func parakeetTokensBecomeWordsAndSentences() {
    let r = ASRResult(text: "Hi there. Bye.", confidence: 1, duration: 3, processingTime: 0.1, tokenTimings: [
        tok(" H", 0.5, 0.6), tok("i", 0.6, 0.8), tok(" there", 0.8, 1.2), tok(".", 1.2, 1.3), tok(" Bye", 2.0, 2.4), tok(".", 2.4, 2.5)])
    let segs = ParakeetTranscriber.segments(from: r)
    #expect(segs.count == 1)
    #expect(segs[0].words?.map(\.text) == ["Hi", "there.", "Bye."])
    let s = splitSentences(segs)
    #expect(s.map(\.text) == ["Hi there.", "Bye."])
    #expect(s[1].start == 2000)
}

@Test func parakeetWithoutTokenTimingsKeepsTheText() {
    #expect(ParakeetTranscriber.segments(from: ASRResult(text: "Hello.", confidence: 1, duration: 2, processingTime: 0)) == [Segment(start: 0, end: 2000, text: "Hello.")])
    #expect(ParakeetTranscriber.segments(from: ASRResult(text: "", confidence: 1, duration: 2, processingTime: 0)).isEmpty)
}

@Test func parakeetMissingFolderSaysSoAndDownloadsNothing() {
    let t = ParakeetTranscriber(folder: URL(fileURLWithPath: "/nonexistent/parakeet"))
    do { _ = try t.transcribe(wav: URL(fileURLWithPath: "/nonexistent/a.wav")); Issue.record("should have thrown") }
    catch { #expect("\(error)".contains("not found at /nonexistent/parakeet")); #expect("\(error)".contains("Nothing was downloaded")) }
}
