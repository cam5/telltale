import AppKit
import AVFoundation
import ApplicationServices

/// The four permissions the recorder needs. `granted` never prompts; `request` asks once, and macOS shows its own dialog
/// or opens the Settings pane. Only Cameron can grant them.
enum Permission: CaseIterable {
    case screenRecording, inputMonitoring, microphone, accessibility

    var title: String {
        switch self {
        case .screenRecording: "Screen Recording"
        case .inputMonitoring: "Input Monitoring"
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        }
    }
    var granted: Bool {
        switch self {
        case .screenRecording: CGPreflightScreenCaptureAccess()
        case .inputMonitoring: CGPreflightListenEventAccess()
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .accessibility: AXIsProcessTrusted()
        }
    }
    func request() {
        switch self {
        case .screenRecording: _ = CGRequestScreenCaptureAccess()
        case .inputMonitoring: _ = CGRequestListenEventAccess()
        case .microphone: AVCaptureDevice.requestAccess(for: .audio) { _ in }
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
    }
}
