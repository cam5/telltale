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
        stack.addArrangedSubview(NSStackView(views: [parakeetRadio, parakeetState]))
        stack.addArrangedSubview(NSButton(title: "Privacy and Licences…", target: controls, action: #selector(Controls.aboutTranscription)))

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
        window.setContentSize(stack.fittingSize); window.center()
        refresh()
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
        let pk = parakeetFolderReady(c.parakeetFolder)
        let use = resolveTranscriber(stored: c.stored, whisper: have != nil, parakeet: pk)
        whisperState.stringValue = have.map { "\($0.id) installed" } ?? "not installed"
        whisperRadio.isEnabled = have != nil && pk      // nothing to pick between with one
        whisperRadio.state = use == .whisper ? .on : .off
        parakeetState.stringValue = pk ? "FluidAudio model folder found" : "model folder not found (\((c.parakeetFolder.path as NSString).abbreviatingWithTildeInPath)); Telltale does not download it"
        parakeetRadio.isEnabled = pk
        parakeetRadio.state = use == .parakeet ? .on : .off
    }

    @objc func pickWhisper() { controls.stored = .whisper; controls.render() }
    @objc func pickParakeet() { controls.stored = .parakeet; controls.render() }
    @objc func installDefault() { controls.startInstall(.small) }
    @objc func installLight() { controls.startInstall(.base) }
    func permission(_ b: NSButton) -> Permission? { Permission.allCases.first { $0.title == b.identifier?.rawValue } }
    @objc func request(_ b: NSButton) { permission(b)?.request() }
    @objc func openPane(_ b: NSButton) { if let p = permission(b) { NSWorkspace.shared.open(p.pane) } }
}
