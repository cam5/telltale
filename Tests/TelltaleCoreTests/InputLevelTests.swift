import Testing
@testable import TelltaleCore

private let builtIn = AudioInputDevice(id: 10, uid: "BuiltIn", name: "Built-in Microphone", isDefault: true)
private let usb = AudioInputDevice(id: 11, uid: "usb:a", name: "USB Mic", isDefault: false)

@Test func theChoiceSurvivesStorage() {
    for c in [InputChoice.unset, .none, .device(uid: "usb:a"), .device(uid: "none"), .device(uid: "")] {
        #expect(InputChoice(stored: c.stored) == c)
    }
    #expect(InputChoice(stored: "garbage") == .unset)
    #expect(InputChoice.device(uid: "none") != InputChoice.none)
}

@Test func aRememberedDeviceThatIsGoneIsNotReplaced() {
    let r = resolveInput(.device(uid: "usb:a"), connected: [builtIn])
    #expect(r == .notConnected(uid: "usb:a"))
    #expect(!r.canStart)
    #expect(r.device == nil)
    #expect(resolveInput(.device(uid: "usb:a"), connected: [builtIn, usb]) == .device(usb))
    #expect(resolveInput(.device(uid: "usb:a"), connected: [builtIn, usb]).canStart)
}

@Test func noMicAndTheDefaultCanStart() {
    #expect(resolveInput(.none, connected: []) == .noMic)
    #expect(resolveInput(.none, connected: []).canStart && !resolveInput(.none, connected: []).mic)
    #expect(resolveInput(.unset, connected: [usb, builtIn]) == .systemDefault(builtIn))
    #expect(resolveInput(.unset, connected: [usb, builtIn]).device == nil)       // nil in Options: the system default
    #expect(!resolveInput(.unset, connected: []).canStart)                        // no input at all
}

@Test func peakIsTheLargestMagnitude() {
    let s: [Float] = [0.1, -0.5, 0.25]
    #expect(s.withUnsafeBufferPointer { peakSample($0.baseAddress!, count: 3) } == 0.5)
    let z = [Float](repeating: 0, count: 4)
    #expect(z.withUnsafeBufferPointer { peakSample($0.baseAddress!, count: 4) } == 0)
}

@Test func aFlatZeroIsNoSignalButNoiseIsNot() {
    let t = LevelTracker()
    #expect(t.state == .waiting)
    for _ in 0..<10 { t.add(peak: 0, seconds: 0.09) }          // 0.9 s: not yet
    #expect(t.state == .level(-120))
    t.add(peak: 0, seconds: 0.09)                               // 0.99 s
    t.add(peak: 0, seconds: 0.09)                               // 1.08 s
    #expect(t.state == .noSignal)
    t.add(peak: 0.001, seconds: 0.09)                           // any noise floor ends it
    #expect(t.state == .level(-60))
    t.add(peak: 0.5, seconds: 0.09)
    guard case .level(let db) = t.state else { Issue.record("expected a level"); return }
    #expect(abs(db - -6.02) < 0.01)
    t.reset()
    #expect(t.state == .waiting)
}

@Test func theMeterTextSeparatesSilenceFromQuiet() {
    #expect(meterText(.noSignal).contains("NO SIGNAL"))
    #expect(meterText(.level(-60)) == "Level: ▯▯▯▯▯▯▯▯ -60 dB")
    #expect(meterText(.level(0)) == "Level: ▮▮▮▮▮▮▮▮ 0 dB")
    #expect(meterText(.level(-30)) == "Level: ▮▮▮▮▯▯▯▯ -30 dB")
    #expect(meterText(.level(-120)).hasSuffix("silent"))
    #expect(!meterText(.level(-120)).contains("NO SIGNAL"))
    #expect(meterText(.waiting).contains("waiting"))
}
