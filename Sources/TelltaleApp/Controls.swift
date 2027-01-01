import AppKit
import AVFoundation
import TelltaleCore
import TelltaleParakeet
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
    var gate = QuitGate()      // jobs still running after Stop, and the one reply to a quit
    var showSettings: () -> Void = {}

    // Audio input: the choice is stored by UID; the meter reads the preview before a recording and the recorder during one.
    let defaults = UserDefaults.standard
    var choice: InputChoice { get { InputChoice(stored: defaults.string(forKey: "audioInput")) } set { defaults.set(newValue.stored, forKey: "audioInput") } }
    var resolution = InputResolution.systemDefault(nil)
    let preview = LevelPreview()
    var meterTimer: Timer?
    var menuOpen = false
    var shownInputs: [AudioInputDevice] = []
    var watcher: InputListWatcher?
    let micItem = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
    let micMenu = NSMenu()
    let meter = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    let start = NSMenuItem(title: "Start Recording", action: #selector(startRecording), keyEquivalent: "")
    let pause = NSMenuItem(title: "Pause", action: #selector(pauseRecording), keyEquivalent: "")
    let resume = NSMenuItem(title: "Resume", action: #selector(resumeRecording), keyEquivalent: "")
    let stop = NSMenuItem(title: "Stop", action: #selector(stopRecording), keyEquivalent: "")
    let folder = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let openLast = NSMenuItem(title: "Open Last Bundle in Finder", action: #selector(openLastBundle), keyEquivalent: "")

    // Transcription: the Install button, its progress and the last transcript's outcome.
    enum Install: Equatable { case idle, downloading(WhisperModel, Int), failed(WhisperModel, String) }
    var install = Install.idle { didSet { render() } }
    var transcribingJobs = 0 { didSet { render() } }    // counts: recordings can overlap their predecessors' jobs
    var transcribing: Bool { transcribingJobs > 0 }
    var transcriptNote: String?
    // Zipping: off by default; the Settings checkbox writes it.
    var zipEnabled: Bool { get { defaults.bool(forKey: "zipSessions") } set { defaults.set(newValue, forKey: "zipSessions") } }
    var zippingJobs = 0 { didSet { render() } }
    var zipping: Bool { zippingJobs > 0 }
    var zipWaiting = 0 { didSet { render() } }         // zip on, stopped, not zipping yet (transcript first)
    var zipOutcome: ZipOutcome? { didSet { render() } }
    var outcomeTask: Task<Void, Never>?
    var zipNote: String?
    let models = modelsFolder()
    var stored: TranscriberChoice? { get { defaults.string(forKey: "transcriber").flatMap(TranscriberChoice.init(rawValue:)) } set { defaults.set(newValue?.rawValue, forKey: "transcriber") } }
    /// The Parakeet model folder the user enabled under Advanced; `nil` until they do. Nothing looks for one by itself.
    var parakeetFolder: URL? { get { defaults.string(forKey: "parakeetFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } } set { defaults.set(newValue?.path, forKey: "parakeetFolder") } }
    var onRender: () -> Void = {}

    override init() {
        super.init()
        last = latestBundle(in: root)
        let m = NSMenu(); m.delegate = self; m.autoenablesItems = false
        for i in [start, pause, resume, stop] { i.target = self; m.addItem(i) }
        m.addItem(.separator())
        micMenu.autoenablesItems = false; micItem.submenu = micMenu; m.addItem(micItem)
        meter.isEnabled = false; m.addItem(meter)
        m.addItem(.separator())
        folder.title = "Saves to \((root.path as NSString).abbreviatingWithTildeInPath)"; folder.isEnabled = false
        m.addItem(folder)
        openLast.target = self; m.addItem(openLast)
        m.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(settingsItem), keyEquivalent: ","); settings.target = self
        m.addItem(settings)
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
        showZipMark()
        start.isEnabled = state.canStart && resolution.canStart; pause.isEnabled = state.canPause
        resume.isEnabled = state.canResume; stop.isEnabled = state.canStop
        // Pause and Resume share a slot: show the one that applies.
        pause.isHidden = state == .paused; resume.isHidden = state != .paused
        openLast.isEnabled = last != nil
        micItem.isEnabled = state == .idle        // the input is fixed for a recording
        micItem.title = "Microphone: " + inputTitle()
        meter.isHidden = !resolution.mic
        meter.title = meterLine()
        onRender()
    }
    /// The zip status at the icon. The recording icon is never covered; the item is wide only while text shows.
    func showZipMark() {
        let mark = zipMark(recording: isRecording, waiting: zipWaiting, zipping: zippingJobs, outcome: zipOutcome)
        guard let b = item.button else { return }
        var text = "", symbol: String?, tip: String?
        switch mark {
        case .none: break
        case .pending: text = "Pending…"; tip = "Telltale: waiting to zip the last recording"
        case .zipping: text = "Zipping…"; tip = "Telltale: zipping the last recording"
        case .success: symbol = "checkmark.circle"; tip = "Telltale: zip done"
        case .failure: symbol = "exclamationmark.triangle"; tip = "Telltale: zip failed, the folder is kept"
        }
        if let symbol {
            let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
            img?.isTemplate = true
            b.image = img
        }
        if let tip { b.toolTip = tip }
        b.title = text
        b.imagePosition = text.isEmpty ? .imageOnly : .imageLeft
        item.length = text.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        if !fadesMark(mark) { restoreOpacity(b) }
    }
    var isRecording: Bool { state == .starting || state == .recording || state == .paused }
    /// Fully opaque at once, also mid-fade: a running animation is removed, not just overwritten.
    func restoreOpacity(_ b: NSStatusBarButton) {
        b.layer?.removeAllAnimations()
        NSAnimationContext.beginGrouping(); NSAnimationContext.current.duration = 0; b.animator().alphaValue = 1; NSAnimationContext.endGrouping()
        b.alphaValue = 1
    }
    /// Shows the outcome, holds it, fades it over 1 s, then restores the normal icon.
    func showOutcome(_ o: ZipOutcome) {
        outcomeTask?.cancel()
        // Arriving during a recording it would show at the next Stop; the Settings note already says it.
        if isRecording { zipOutcome = nil; return }
        zipOutcome = o
        let hold: Double = o == .success ? 1 : 3
        outcomeTask = Task {
            try? await Task.sleep(for: .seconds(hold))
            // Fade only while the mark shown is still this outcome; a recording or another job has replaced it otherwise.
            guard !Task.isCancelled else { return }
            // Not shown now (another job or a recording took the icon): drop it, so it never comes back later.
            guard let b = item.button, fadesMark(currentMark()) else { zipOutcome = nil; return }
            NSAnimationContext.beginGrouping(); NSAnimationContext.current.duration = 1; b.animator().alphaValue = 0; NSAnimationContext.endGrouping()
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            zipOutcome = nil       // render() restores the opacity
        }
    }
    func currentMark() -> ZipMark { zipMark(recording: isRecording, waiting: zipWaiting, zipping: zippingJobs, outcome: zipOutcome) }
    func menuNeedsUpdate(_ menu: NSMenu) { last = last ?? latestBundle(in: root); if menu === item.menu { refreshInputs() }; render() }

    // MARK: audio input
    func inputTitle() -> String {
        switch resolution {
        case .noMic: return "None (no mic)"
        case .systemDefault(let d): return d.map { "\($0.name) (system default)" } ?? "no input available"
        case .device(let d): return d.name
        case .notConnected: return "\(defaults.string(forKey: "audioInputName") ?? "chosen input") (not connected)"
        }
    }
    /// The recorder's own buffers during a recording, the preview's otherwise.
    func meterLine() -> String {
        if let r = recorder { return meterText(r.level.state) }
        if !Permission.microphone.granted { return "Level: Microphone is not granted (Settings…)" }
        if case .notConnected = resolution { return "Level: input not connected; pick another" }
        return menuOpen ? meterText(preview.level.state) : "Level: shown while this menu is open"
    }
    func refreshInputs() {
        let devices = audioInputs(); shownInputs = devices
        resolution = resolveInput(choice, connected: devices)
        micMenu.removeAllItems()
        for d in devices {
            let i = NSMenuItem(title: d.isDefault ? "\(d.name) (system default)" : d.name, action: #selector(pickInput(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = d
            i.state = resolution.device?.uid == d.uid || (choice == .unset && d.isDefault) ? .on : .off
            micMenu.addItem(i)
        }
        if case .notConnected = resolution {
            let i = NSMenuItem(title: inputTitle(), action: nil, keyEquivalent: ""); i.isEnabled = false; i.state = .on
            micMenu.insertItem(i, at: 0)
        }
        micMenu.addItem(.separator())
        let none = NSMenuItem(title: "None (no mic)", action: #selector(pickNone), keyEquivalent: ""); none.target = self
        none.state = choice == .none ? .on : .off
        micMenu.addItem(none)
    }
    @objc func pickInput(_ i: NSMenuItem) {
        guard let d = i.representedObject as? AudioInputDevice else { return }
        choice = .device(uid: d.uid); defaults.set(d.name, forKey: "audioInputName")
        refreshInputs(); render(); restartPreview()
    }
    @objc func pickNone() { choice = .none; refreshInputs(); render(); restartPreview() }

    /// The mic opens only while the menu is open, and only when nothing is recording.
    func restartPreview() {
        preview.stop()
        guard menuOpen, state == .idle, resolution.mic, resolution.canStart, Permission.microphone.granted else { return }
        do { try preview.start(resolution.device) } catch { warn("level preview: \(error)") }
    }
    func menuWillOpen(_ menu: NSMenu) {
        guard menu === item.menu else { return }
        menuOpen = true; refreshInputs(); restartPreview(); render()
        watcher = InputListWatcher { [weak self] in MainActor.assumeIsolated { self?.inputsChanged() } }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.meter.title = self?.meterLine() ?? "" } }
        RunLoop.main.add(t, forMode: .common)    // a menu tracks in its own run loop mode
        meterTimer = t
    }
    /// A device came or went while the menu is open: rebuild the submenu and Start, and move the preview off a vanished device.
    func inputsChanged() {
        guard shouldRefreshInputs(menuOpen: menuOpen, shown: shownInputs, now: audioInputs()) else { return }
        refreshInputs(); render(); restartPreview()
    }
    func menuDidClose(_ menu: NSMenu) {
        guard menu === item.menu else { return }
        menuOpen = false; watcher = nil; meterTimer?.invalidate(); meterTimer = nil; preview.stop(); render()
    }

    func alert(_ title: String, _ detail: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = detail; a.alertStyle = .warning
        NSApp.activate(); a.runModal()
    }

    @objc func startRecording() {
        refreshInputs(); preview.stop()
        guard state.canStart, resolution.canStart else { return }
        let dir = root.appendingPathComponent(sessionFolderName(Date()), isDirectory: true)
        var o = Options(); o.out = dir.path; o.mic = resolution.mic; o.input = resolution.device
        let r = Recorder(o)
        r.onPauseChange = { [weak self] p in MainActor.assumeIsolated { if self?.state == .recording || self?.state == .paused { self?.state = p ? .paused : .recording } } }
        outcomeTask?.cancel(); zipOutcome = nil      // a checkmark in its hold or fade must not touch the red icon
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
                settleQuit()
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
        var done: URL?
        do {
            try await r.stop()
            last = current; done = current
        } catch {
            alert("Telltale could not finish the bundle", "\(error)\n\nWhat was written is in \(current?.path ?? "?").")
        }
        let wantZip = done != nil && zipEnabled
        if done != nil { gate.begin() }    // before idle, so a quit in between sees the job
        if wantZip { outcomeTask?.cancel(); zipOutcome = nil; zipWaiting += 1 }
        recorder = nil; current = nil; state = .idle
        if let done {
            await transcribeLast(done)     // the menu is free meanwhile; quitting waits for it
            if wantZip { await zipLast(done) }
            gate.end()
        }
        settleQuit()
    }
    /// Replies to a pending quit once no recording and no transcription or zip is left. Only once.
    func settleQuit() {
        if gate.settle(recording: state != .idle) { NSApp.reply(toApplicationShouldTerminate: true) }
    }

    // MARK: transcription
    /// The only network call Telltale makes: it runs only from the Install buttons in the Settings window.
    func startInstall(_ m: WhisperModel) {
        guard install == .idle || { if case .failed = install { return true }; return false }() else { return }
        install = .downloading(m, 0)
        let installer = ModelInstaller(model: m, folder: models) { [weak self] done, total in
            let pct = Int(Double(done) / Double(max(total, 1)) * 100)
            DispatchQueue.main.async { MainActor.assumeIsolated { if case .downloading(let cur, let old) = self?.install, cur == m, pct != old { self?.install = .downloading(m, pct) } } }
        }
        Task {
            do { try await installer.install(); install = .idle; transcriptNote = nil }
            catch { install = .failed(m, "\(error)"); warn("install \(m.id): \(error)") }
        }
    }
    /// After a recording: with a model installed, the bundle gets a transcript. Offline; nothing leaves the Mac.
    func transcribeLast(_ dir: URL) async {
        let whisper = Bundle.main.resourceURL.flatMap { installedTranscriber(resources: $0, models: models) }
        let folder = parakeetFolder
        let pk = folder.map(parakeetFolderReady) ?? false
        let driver: Transcriber
        switch resolveTranscriber(stored: stored, whisper: whisper != nil, parakeet: pk) {
        case .whisper?: driver = whisper!
        case .parakeet?: driver = ParakeetTranscriber(folder: folder!)
        case nil: return
        }
        transcribingJobs += 1; transcriptNote = nil
        do {
            let n = try await Task.detached { try await transcribeBundle(dir, driver: driver) }.value
            transcriptNote = "Last recording: \(n) sentences in transcript.json"
        } catch { transcriptNote = "Transcription failed: \(error)"; warn("transcribe: \(error)") }
        transcribingJobs -= 1
    }
    /// Off the main actor. The folder stays; a failure leaves no partial zip and a note in Settings.
    func zipLast(_ dir: URL) async {
        zipWaiting -= 1; zippingJobs += 1; zipNote = nil
        var made: URL?
        do {
            let z = try await Task.detached { try zipBundle(dir) }.value
            zipNote = "Last recording zipped: \(z.lastPathComponent)"; made = z
        } catch { zipNote = "Zip failed, the folder is kept: \(error)"; warn("zip: \(error)") }
        zippingJobs -= 1
        showOutcome(made == nil ? .failure : .success)
        // Finder only when no recording is running and the app is not on its way out; skipped means skipped.
        if let made, opensFinder(recording: isRecording, quitPending: gate.quitPending) { NSWorkspace.shared.activateFileViewerSelecting([made]) }
    }
    @objc func aboutTranscription() {
        let a = NSAlert(); a.messageText = "Transcription: privacy and licences"
        a.informativeText = """
        Install Whisper downloads one model file from huggingface.co, only when you click it. That download is the only network call Telltale makes. \
        No recording, transcript or metadata is ever sent anywhere, and there is no telemetry. Transcription runs on this Mac.

        The file is checked against a published SHA-256 checksum; one that does not match is deleted. Models are kept in \
        ~/Library/Application Support/Telltale/models.

        whisper.cpp, (c) 2023-2026 The ggml authors, MIT licence. Whisper models, (c) 2022 OpenAI, MIT licence, in the \
        ggml format published by the whisper.cpp author. Silero VAD, (c) Silero Team, MIT licence. Full texts: NOTICES.md.
        """
        NSApp.activate(); a.runModal()
    }

    @objc func openLastBundle() {
        guard let u = last ?? latestBundle(in: root) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([u])
    }
    @objc func settingsItem() { showSettings() }
    @objc func quit() { NSApp.terminate(nil) }

    /// Quit: ends at once only with nothing open. A recording is stopped first; its transcript and zip are waited for too.
    func shouldTerminateNow() -> Bool {
        quitWhenDone = true
        if gate.request(recording: state != .idle) { return true }
        if state.canStop { Task { await finish() } }   // starting/stopping: the task in flight carries on
        return false
    }
}
