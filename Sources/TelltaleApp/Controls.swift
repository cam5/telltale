import AppKit
import TelltaleRecorder

/// The status item and its menu. One `Recorder` per recording, the same class the CLI uses.
@MainActor final class Controls: NSObject, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let root = defaultBundleRoot()
    var state = ControlState.idle { didSet { render() } }
    var recorder: Recorder?
    var current: URL?
    var last: URL?
    var quitWhenDone = false
    var showPermissions: () -> Void = {}

    let start = NSMenuItem(title: "Start Recording", action: #selector(startRecording), keyEquivalent: "")
    let pause = NSMenuItem(title: "Pause", action: #selector(pauseRecording), keyEquivalent: "")
    let resume = NSMenuItem(title: "Resume", action: #selector(resumeRecording), keyEquivalent: "")
    let stop = NSMenuItem(title: "Stop", action: #selector(stopRecording), keyEquivalent: "")
    let folder = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let openLast = NSMenuItem(title: "Open Last Bundle in Finder", action: #selector(openLastBundle), keyEquivalent: "")

    override init() {
        super.init()
        last = latestBundle(in: root)
        let m = NSMenu(); m.delegate = self; m.autoenablesItems = false
        for i in [start, pause, resume, stop] { i.target = self; m.addItem(i) }
        m.addItem(.separator())
        folder.title = "Saves to \((root.path as NSString).abbreviatingWithTildeInPath)"; folder.isEnabled = false
        m.addItem(folder)
        openLast.target = self; m.addItem(openLast)
        m.addItem(.separator())
        let perms = NSMenuItem(title: "Permissions…", action: #selector(permissions), keyEquivalent: ""); perms.target = self
        m.addItem(perms)
        let q = NSMenuItem(title: "Quit Telltale", action: #selector(quit), keyEquivalent: "q"); q.target = self
        m.addItem(q)
        item.menu = m
        render()
    }

    func render() {
        let img = NSImage(systemSymbolName: state.symbol, accessibilityDescription: state.label)
        img?.isTemplate = state != .recording   // recording keeps its own colour
        item.button?.image = img
        if state == .recording, #available(macOS 12, *) {
            item.button?.image = img?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.systemRed]))
        }
        item.button?.toolTip = state.label
        start.isEnabled = state.canStart; pause.isEnabled = state.canPause
        resume.isEnabled = state.canResume; stop.isEnabled = state.canStop
        // Pause and Resume share a slot: show the one that applies.
        pause.isHidden = state == .paused; resume.isHidden = state != .paused
        openLast.isEnabled = last != nil
    }
    func menuNeedsUpdate(_ menu: NSMenu) { last = last ?? latestBundle(in: root); render() }

    func alert(_ title: String, _ detail: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = detail; a.alertStyle = .warning
        NSApp.activate(); a.runModal()
    }

    @objc func startRecording() {
        guard state.canStart else { return }
        let dir = root.appendingPathComponent(sessionFolderName(Date()), isDirectory: true)
        var o = Options(); o.out = dir.path
        let r = Recorder(o)
        r.onPauseChange = { [weak self] p in MainActor.assumeIsolated { if self?.state == .recording || self?.state == .paused { self?.state = p ? .paused : .recording } } }
        recorder = r; current = dir; state = .starting
        Task {
            do {
                try await r.start()
                state = .recording
                if quitWhenDone { await finish() }
            } catch {
                await r.abort()
                recorder = nil; current = nil; state = .idle
                alert("Telltale could not start recording", "\(error)")
                if quitWhenDone { NSApp.reply(toApplicationShouldTerminate: true) }
            }
        }
    }
    @objc func pauseRecording() { recorder?.pause() }
    @objc func resumeRecording() { recorder?.resume() }
    @objc func stopRecording() { Task { await finish() } }

    /// Stops and finishes the bundle. A failure is shown; the app keeps running unless it is quitting.
    func finish() async {
        guard let r = recorder, state.canStop else { return }
        state = .stopping
        do {
            try await r.stop()
            last = current
        } catch {
            alert("Telltale could not finish the bundle", "\(error)\n\nWhat was written is in \(current?.path ?? "?").")
        }
        recorder = nil; current = nil; state = .idle
        if quitWhenDone { NSApp.reply(toApplicationShouldTerminate: true) }
    }

    @objc func openLastBundle() {
        guard let u = last ?? latestBundle(in: root) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([u])
    }
    @objc func permissions() { showPermissions() }
    @objc func quit() { NSApp.terminate(nil) }

    /// Quit while recording: stop first, then let the app go. Returns whether to terminate now.
    func shouldTerminateNow() -> Bool {
        switch state {
        case .idle: return true
        case .recording, .paused: quitWhenDone = true; Task { await finish() }; return false
        case .starting, .stopping: quitWhenDone = true; return false   // the task in flight replies when it ends
        }
    }
}
