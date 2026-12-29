import Testing
@testable import TelltaleCore

@Suite struct ZipStatusTests {
    @Test func nothingRunningShowsNothing() {
        #expect(zipMark(recording: false, waiting: 0, zipping: 0, outcome: nil) == .none)
    }
    @Test func pendingWhileWaitingForTranscript() {
        #expect(zipMark(recording: false, waiting: 1, zipping: 0, outcome: nil) == .pending)
    }
    @Test func zippingOnceTheZipStarts() {
        #expect(zipMark(recording: false, waiting: 0, zipping: 1, outcome: nil) == .zipping)
    }
    @Test func successAndFailureShowWhenNoJobIsLeft() {
        #expect(zipMark(recording: false, waiting: 0, zipping: 0, outcome: .success) == .success)
        #expect(zipMark(recording: false, waiting: 0, zipping: 0, outcome: .failure) == .failure)
    }
    @Test func recordingWinsOverEveryZipState() {
        for (w, z, o) in [(1, 0, nil), (0, 1, nil), (0, 0, ZipOutcome.success), (0, 0, .failure), (1, 1, nil)] as [(Int, Int, ZipOutcome?)] {
            #expect(zipMark(recording: true, waiting: w, zipping: z, outcome: o) == .none)
        }
    }
    @Test func overlappingJobsKeepTheStatusUntilTheLastEnds() {
        // Job A zips while job B waits for its transcript.
        #expect(zipMark(recording: false, waiting: 1, zipping: 1, outcome: nil) == .zipping)
        // A ends with a success; B is still waiting: pending, no checkmark yet.
        #expect(zipMark(recording: false, waiting: 1, zipping: 0, outcome: .success) == .pending)
        // B starts zipping.
        #expect(zipMark(recording: false, waiting: 0, zipping: 1, outcome: .success) == .zipping)
        // B ends: the checkmark.
        #expect(zipMark(recording: false, waiting: 0, zipping: 0, outcome: .success) == .success)
    }
}

@Suite struct ZipFadeTests {
    @Test func onlyOutcomesFade() {
        #expect(fadesMark(.success) && fadesMark(.failure))
        #expect(![ZipMark.none, .pending, .zipping].contains(where: fadesMark))
    }
    @Test func finderSkippedWhileRecordingOrQuitting() {
        #expect(opensFinder(recording: false, quitPending: false))
        #expect(!opensFinder(recording: true, quitPending: false))
        #expect(!opensFinder(recording: false, quitPending: true))
    }
}
