import AppKit
import TelltaleCore
import TelltaleParakeet

extension Permission {
    /// The System Settings pane that lists this permission.
    var pane: URL {
        let key: String
        switch self {
        case .screenRecording: key = "Privacy_ScreenCapture"
        case .inputMonitoring: key = "Privacy_ListenEvent"
        case .microphone: key = "Privacy_Microphone"
        case .accessibility: key = "Privacy_Accessibility"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(key)")!
    }
}

/// The one Settings window: the transcriber choice and the four permissions. Reused when open; closing it leaves the app running.
@MainActor final class SettingsWindow: NSObject {
    let controls: Controls
    let window: NSWindow
    // Transcription
    let status = NSTextField(labelWithString: "")
    let whisperRadio = NSButton(radioButtonWithTitle: "Whisper", target: nil, action: nil)
    let whisperState = NSTextField(labelWithString: "")
    let install = NSButton(title: "", target: nil, action: nil)
    let light = NSButton(title: "", target: nil, action: nil)
    let parakeetRadio = NSButton(radioButtonWithTitle: "Parakeet v3", target: nil, action: nil)
    let parakeetState = NSTextField(labelWithString: "")
    // Advanced: nothing here runs until a click.
    let disclosure = NSButton(title: "Advanced", target: nil, action: nil)
    let advanced = NSStackView()
    let scan = NSButton(title: "Scan for models", target: nil, action: nil)
    let choose = NSButton(title: "Choose folder…", target: nil, action: nil)
    let found = NSTextField(wrappingLabelWithString: "")
    let use = NSButton(title: "Use this model", target: nil, action: nil)
    var candidate: URL?
    // Zip
    let zipBox = NSButton(checkboxWithTitle: "Zip each recording when it's finished", target: nil, action: nil)
    let zipStatus = NSTextField(labelWithString: "")
    // Permissions
    var labels: [Permission: NSTextField] = [:]
    var requests: [Permission: NSButton] = [:]

    init(_ controls: Controls) {
        self.controls = controls
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        let stack = NSStackView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        func head(_ s: String) -> NSTextField { let h = NSTextField(labelWithString: s); h.font = .boldSystemFont(ofSize: 13); return h }

        stack.addArrangedSubview(head("Transcription"))
        status.textColor = .secondaryLabelColor
        stack.addArrangedSubview(status)
        whisperRadio.target = self; whisperRadio.action = #selector(pickWhisper)
        parakeetRadio.target = self; parakeetRadio.action = #selector(pickParakeet)
        install.target = self; install.action = #selector(installDefault)
        light.target = self; light.action = #selector(installLight)
        stack.addArrangedSubview(NSStackView(views: [whisperRadio, whisperState, install, light]))
        stack.addArrangedSubview(parakeetRadio)
        stack.addArrangedSubview(parakeetState)
        disclosure.setButtonType(.pushOnPushOff); disclosure.bezelStyle = .disclosure; disclosure.title = ""; disclosure.state = .off
        disclosure.target = self; disclosure.action = #selector(toggleAdvanced)
        let adv = NSStackView(views: [disclosure, NSTextField(labelWithString: "Advanced")]); adv.spacing = 4
        stack.addArrangedSubview(adv)
        advanced.orientation = .vertical; advanced.alignment = .leading; advanced.spacing = 8
        let useHead = NSTextField(labelWithString: "Use a model already on this Mac"); useHead.font = .boldSystemFont(ofSize: 12)
        scan.target = self; scan.action = #selector(scanModels)
        choose.target = self; choose.action = #selector(chooseFolder)
        use.target = self; use.action = #selector(useCandidate)
        found.preferredMaxLayoutWidth = 420
        advanced.addArrangedSubview(useHead)
        advanced.addArrangedSubview(NSStackView(views: [scan, choose]))
        advanced.addArrangedSubview(found)
        advanced.addArrangedSubview(use)
        advanced.isHidden = true
        stack.addArrangedSubview(advanced)
        stack.addArrangedSubview(NSButton(title: "Privacy and Licences…", target: controls, action: #selector(Controls.aboutTranscription)))

        stack.addArrangedSubview(head("Zip"))
        zipBox.target = self; zipBox.action = #selector(toggleZip)
        zipStatus.textColor = .secondaryLabelColor
        stack.addArrangedSubview(zipBox)
        stack.addArrangedSubview(zipStatus)

        stack.addArrangedSubview(head("Permissions"))
        for p in Permission.allCases {
            let name = NSTextField(labelWithString: p.title); name.widthAnchor.constraint(equalToConstant: 130).isActive = true
            let state = NSTextField(labelWithString: ""); state.widthAnchor.constraint(equalToConstant: 90).isActive = true
            let ask = NSButton(title: "Request", target: self, action: #selector(request(_:)))
            ask.identifier = NSUserInterfaceItemIdentifier(p.title)
            let open = NSButton(title: "Open System Settings", target: self, action: #selector(openPane(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(p.title)
            labels[p] = state; requests[p] = ask
            stack.addArrangedSubview(NSStackView(views: [name, state, ask, open]))
        }
        window.title = "Telltale Settings"; window.contentView = stack; window.isReleasedWhenClosed = false
        refresh(); window.center()
    }

    func show() { refresh(); window.makeKeyAndOrderFront(nil); NSApp.activate() }

    /// Reads the controller's state; cheap, and called on every render and once a second (grants are made in System Settings).
    func refresh() {
        for p in Permission.allCases {
            let ok = p.granted
            labels[p]?.stringValue = ok ? "Granted" : "Not granted"
            labels[p]?.textColor = ok ? .systemGreen : .systemRed
            requests[p]?.isEnabled = !ok
        }
        let c = controls
        let have = WhisperModel.installed(in: c.models)
        let busy: Bool
        switch c.install {
        case .downloading(let m, let pct): busy = true; status.stringValue = "Downloading \(m.id): \(pct)%"
        case .failed(let m, let why): busy = false; status.stringValue = "Install of \(m.id) failed: \(why)"
        case .idle:
            busy = false
            status.stringValue = c.transcribing ? "Transcribing the last recording…"
                : c.transcriptNote ?? (have.map { "\($0.id) is installed; recordings get a transcript" } ?? "No model installed: recordings have no transcript")
        }
        func label(_ m: WhisperModel, _ light: Bool) -> String {
            let mb = Int((Double(m.bytes) / 1e6).rounded())
            if case .failed(let f, _) = c.install, f == m { return "Retry install of \(m.id) (\(mb) MB)" }
            return have == m ? "\(m.id) installed" : "Install \(light ? "light model " : "")\(m.id) (\(mb) MB)"
        }
        install.title = label(.small, false); light.title = label(.base, true)
        install.isEnabled = !busy && have != .small
        light.isEnabled = !busy && have == nil
        light.isHidden = have == .small
        // Parakeet is named at top level only once the user has enabled a folder under Advanced.
        let folder = c.parakeetFolder
        let pk = folder.map(parakeetFolderReady) ?? false
        let choice = resolveTranscriber(stored: c.stored, whisper: have != nil, parakeet: pk)
        whisperState.stringValue = have.map { "\($0.id) installed" } ?? "not installed"
        whisperRadio.isHidden = !pk; parakeetRadio.isHidden = folder == nil; parakeetState.isHidden = folder == nil
        whisperRadio.isEnabled = have != nil && pk      // nothing to pick between with one
        whisperRadio.state = choice == .whisper ? .on : .off
        parakeetRadio.isEnabled = pk
        parakeetRadio.state = choice == .parakeet ? .on : .off
        if let folder {
            parakeetState.stringValue = pk ? "model in \(tilde(folder))"
                : "model folder is gone (\(tilde(folder))); using Whisper" + (have == nil ? " once installed" : "")
        }
        use.isHidden = candidate == nil
        zipBox.state = c.zipEnabled ? .on : .off
        zipStatus.stringValue = c.zipping ? "Zipping the last recording…" : c.zipNote ?? "Off: the folder in ~/Movies/Telltale is all there is"
        if !c.zipping && c.zipNote == nil && c.zipEnabled { zipStatus.stringValue = "On: a session-….zip is written beside each folder" }
        resize()
    }

    func tilde(_ u: URL) -> String { (u.path as NSString).abbreviatingWithTildeInPath }
    func resize() { let s = window.contentView!.fittingSize; if window.contentRect(forFrameRect: window.frame).size != s { window.setContentSize(s) } }

    @objc func toggleAdvanced() { advanced.isHidden = disclosure.state != .on; resize() }
    /// Looks only in FluidAudio's folder, and only on this click.
    @objc func scanModels() {
        let models = ParakeetTranscriber.defaultFolder.deletingLastPathComponent()
        if let hit = scanForParakeet(in: models) { offer(hit) }
        else { candidate = nil; found.stringValue = "Nothing found in \(tilde(models)). Telltale does not download models for this; Choose folder… picks one you already have."; refresh() }
    }
    @objc func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.message = "Choose a Parakeet v3 model folder"; panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let why = parakeetFolderProblem(url) { candidate = nil; found.stringValue = why; refresh() } else { offer(url) }
    }
    func offer(_ url: URL) { candidate = url; found.stringValue = "Found a Parakeet v3 model in \(tilde(url))."; refresh() }
    @objc func useCandidate() {
        guard let url = candidate else { return }
        controls.parakeetFolder = url; controls.stored = .parakeet
        candidate = nil; found.stringValue = "Using the model in \(tilde(url)) for the next recording."
        controls.render()
    }

    @objc func toggleZip() { controls.zipEnabled = zipBox.state == .on; refresh() }
    @objc func pickWhisper() { controls.stored = .whisper; controls.render() }
    @objc func pickParakeet() { controls.stored = .parakeet; controls.render() }
    @objc func installDefault() { controls.startInstall(.small) }
    @objc func installLight() { controls.startInstall(.base) }
    func permission(_ b: NSButton) -> Permission? { Permission.allCases.first { $0.title == b.identifier?.rawValue } }
    @objc func request(_ b: NSButton) { permission(b)?.request() }
    @objc func openPane(_ b: NSButton) { if let p = permission(b) { NSWorkspace.shared.open(p.pane) } }
}
