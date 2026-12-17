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
    var showPermissions: () -> Void = {}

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
    var transcribing = false { didSet { render() } }
    var transcriptNote: String?
    let models = modelsFolder()
    let tMenu = NSMenu()
    let tItem = NSMenuItem(title: "Transcription", action: nil, keyEquivalent: "")
    let tStatus = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let tInstall = NSMenuItem(title: "", action: #selector(installDefault), keyEquivalent: "")
    let tLight = NSMenuItem(title: "", action: #selector(installLight), keyEquivalent: "")
    // The choice, one level up: Whisper's state and Install, and Parakeet, each a menu item that picks it.
    var stored: TranscriberChoice? { get { defaults.string(forKey: "transcriber").flatMap(TranscriberChoice.init(rawValue:)) } set { defaults.set(newValue?.rawValue, forKey: "transcriber") } }
    let parakeetFolder = ParakeetTranscriber.defaultFolder
    let wItem = NSMenuItem(title: "", action: #selector(whisperItem), keyEquivalent: "")
    let pItem = NSMenuItem(title: "", action: #selector(pickParakeet), keyEquivalent: "")
    let tAbout = NSMenuItem(title: "Privacy and Licences…", action: #selector(aboutTranscription), keyEquivalent: "")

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
        for i in [wItem, pItem] { i.target = self; m.addItem(i) }
        tMenu.autoenablesItems = false; tItem.submenu = tMenu
        tStatus.isEnabled = false; tMenu.addItem(tStatus); tMenu.addItem(tInstall); tMenu.addItem(tLight); tMenu.addItem(.separator()); tMenu.addItem(tAbout)
        for i in [tInstall, tLight, tAbout] { i.target = self }
        m.addItem(tItem)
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
        start.isEnabled = state.canStart && resolution.canStart; pause.isEnabled = state.canPause
        resume.isEnabled = state.canResume; stop.isEnabled = state.canStop
        // Pause and Resume share a slot: show the one that applies.
        pause.isHidden = state == .paused; resume.isHidden = state != .paused
        openLast.isEnabled = last != nil
        micItem.isEnabled = state == .idle        // the input is fixed for a recording
        micItem.title = "Microphone: " + inputTitle()
        meter.isHidden = !resolution.mic
        meter.title = meterLine()
        renderTranscription()
    }
    func renderTranscription() {
        let have = WhisperModel.installed(in: models)
        let busy: Bool
        switch install {
        case .downloading(let m, let pct): busy = true; tStatus.title = "Downloading \(m.id): \(pct)%"
        case .failed(let m, let why): busy = false; tStatus.title = "Install of \(m.id) failed: \(why)"
        case .idle:
            busy = false
            tStatus.title = transcribing ? "Transcribing the last recording…"
                : transcriptNote ?? (have.map { "\($0.id) is installed; recordings get a transcript" } ?? "No model installed: recordings have no transcript")
        }
        func label(_ m: WhisperModel, _ light: Bool) -> String {
            let mb = Int((Double(m.bytes) / 1e6).rounded())
            if case .failed(let f, _) = install, f == m { return "Retry install of \(m.id) (\(mb) MB)" }
            return have == m ? "\(m.id) installed" : "Install \(light ? "light model " : "")\(m.id) (\(mb) MB)"
        }
        tInstall.title = label(.small, false); tLight.title = label(.base, true)
        tInstall.isEnabled = !busy && have != .small; tLight.isEnabled = !busy && have == nil
        tLight.isHidden = have == .small
        tItem.title = "More Transcription Options"
        // Top level: Whisper (install or pick) and Parakeet (pick; never downloaded).
        let pk = parakeetFolderReady(parakeetFolder)
        let use = resolveTranscriber(stored: stored, whisper: have != nil, parakeet: pk)
        switch install {
        case .downloading(let m, let pct): wItem.title = "Whisper: downloading \(m.id), \(pct)%"; wItem.isEnabled = false
        case .failed(let m, _): wItem.title = "Whisper: install failed. Retry install of \(m.id)"; wItem.isEnabled = true
        case .idle:
            if let h = have { wItem.title = "Whisper (\(h.id))"; wItem.isEnabled = pk }   // nothing to pick between with one
            else { wItem.title = "Install Whisper (\(Int((Double(WhisperModel.small.bytes) / 1e6).rounded())) MB download)"; wItem.isEnabled = true }
        }
        wItem.state = use == .whisper ? .on : .off
        pItem.title = pk ? "Parakeet v3 (FluidAudio model folder)" : "Parakeet v3: model folder not found"
        pItem.isEnabled = pk; pItem.state = use == .parakeet ? .on : .off
        pItem.toolTip = pk ? nil : "Looked in \((parakeetFolder.path as NSString).abbreviatingWithTildeInPath). Telltale does not download it."
    }
    /// Whisper's top-level item installs when no model is there (or a retry is due) and otherwise picks Whisper.
    @objc func whisperItem() {
        if WhisperModel.installed(in: models) == nil { startInstall(.small) }
        else if case .failed(let m, _) = install { startInstall(m) }
        else { stored = .whisper; render() }
    }
    @objc func pickParakeet() { stored = .parakeet; render() }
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
        if !Permission.microphone.granted { return "Level: Microphone is not granted (Permissions…)" }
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
        var done: URL?
        do {
            try await r.stop()
            last = current; done = current
        } catch {
            alert("Telltale could not finish the bundle", "\(error)\n\nWhat was written is in \(current?.path ?? "?").")
        }
        recorder = nil; current = nil; state = .idle
        if let done { await transcribeLast(done) }     // the menu is free meanwhile; quitting waits for it
        if quitWhenDone { NSApp.reply(toApplicationShouldTerminate: true) }
    }

    // MARK: transcription
    @objc func installDefault() { startInstall(.small) }
    @objc func installLight() { startInstall(.base) }
    /// The only network call Telltale makes: it runs only from these two menu items.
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
        let pk = parakeetFolderReady(parakeetFolder)
        let driver: Transcriber
        switch resolveTranscriber(stored: stored, whisper: whisper != nil, parakeet: pk) {
        case .whisper?: driver = whisper!
        case .parakeet?: driver = ParakeetTranscriber(folder: parakeetFolder)
        case nil: return
        }
        transcribing = true; transcriptNote = nil
        do {
            let n = try await Task.detached { try await transcribeBundle(dir, driver: driver) }.value
            transcriptNote = "Last recording: \(n) sentences in transcript.json"
        } catch { transcriptNote = "Transcription failed: \(error)"; warn("transcribe: \(error)") }
        transcribing = false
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
