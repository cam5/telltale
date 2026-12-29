import Testing
@testable import TelltaleCore

private enum Call { case request, settle }
private func ask(_ g: inout QuitGate, _ c: Call, _ recording: Bool) -> Bool {
    c == .request ? g.request(recording: recording) : g.settle(recording: recording)
}

@Suite struct QuitGateTests {
    @Test func idleQuitEndsAtOnce() {
        var g = QuitGate()
        #expect(ask(&g, .request, false))
        #expect(!ask(&g, .settle, false))   // exactly once
    }
    @Test func quitWaitsForEveryJob() {
        var g = QuitGate()
        g.begin(); g.begin()                   // a transcription and, in the same window, a zip
        #expect(!ask(&g, .request, false))
        g.end(); #expect(!ask(&g, .settle, false))
        g.end(); #expect(ask(&g, .settle, false))
        #expect(!ask(&g, .settle, false))
    }
    @Test func newRecordingInTheWindowHoldsTheReply() {
        var g = QuitGate()
        g.begin()
        g.end(); g.begin()                     // the next job starts as the first ends
        #expect(!ask(&g, .request, false))
        g.end()
        #expect(!ask(&g, .settle, true))    // a recording is open
        #expect(ask(&g, .settle, false))
    }
    @Test func quitDuringRecordingWaitsForItsJobs() {
        var g = QuitGate()
        #expect(!ask(&g, .request, true))
        g.begin()                              // stop finished, transcript starts before the state is idle
        #expect(!ask(&g, .settle, false))
        g.end()
        #expect(ask(&g, .settle, false))
    }
    @Test func noReplyWithoutQuit() {
        var g = QuitGate()
        g.begin(); g.end()
        #expect(!ask(&g, .settle, false))
    }
}
