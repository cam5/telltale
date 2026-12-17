import AppKit
import TelltaleRecorder

/// One row per permission: its name, whether it is granted, and a button that asks for it.
@MainActor final class Rows: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var labels: [Permission: NSTextField] = [:]
    var buttons: [Permission: NSButton] = [:]
    var timer: Timer?
    var controls: Controls!

    func applicationDidFinishLaunching(_ n: Notification) {
        let stack = NSStackView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        let head = NSTextField(labelWithString: "Telltale needs these four permissions")
        head.font = .boldSystemFont(ofSize: 13)
        stack.addArrangedSubview(head)
        for p in Permission.allCases {
            let name = NSTextField(labelWithString: p.title); name.widthAnchor.constraint(equalToConstant: 130).isActive = true
            let state = NSTextField(labelWithString: ""); state.widthAnchor.constraint(equalToConstant: 90).isActive = true
            let b = NSButton(title: "Request", target: self, action: #selector(request(_:)))
            b.identifier = NSUserInterfaceItemIdentifier(p.title)
            labels[p] = state; buttons[p] = b
            stack.addArrangedSubview(NSStackView(views: [name, state, b]))
        }
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Telltale"; window.contentView = stack; window.isReleasedWhenClosed = false
        window.setContentSize(stack.fittingSize); window.center()
        controls = Controls()
        controls.showPermissions = { [unowned self] in self.window.makeKeyAndOrderFront(nil); NSApp.activate() }
        // Opens on launch only while something is missing; the menu's "Permissions…" opens it any time.
        if !Permission.allCases.allSatisfy(\.granted) { controls.showPermissions() }
        refresh()
        // A grant is made in System Settings, not here: poll so the row changes without a relaunch.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { self.refresh() } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        controls.shouldTerminateNow() ? .terminateNow : .terminateLater
    }
    func refresh() {
        for p in Permission.allCases {
            let ok = p.granted
            labels[p]?.stringValue = ok ? "Granted" : "Not granted"
            labels[p]?.textColor = ok ? .systemGreen : .systemRed
            buttons[p]?.isEnabled = !ok
        }
    }
    @objc func request(_ b: NSButton) {
        Permission.allCases.first { $0.title == b.identifier?.rawValue }?.request()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = Rows()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)   // a menu bar app: no Dock icon (LSUIElement says the same)
    app.run()
}
