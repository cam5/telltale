import AppKit
import TelltaleRecorder

/// The app delegate: the controls (status item), the Settings window and a minimal main menu for the Dock presence.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var controls: Controls!
    var settings: SettingsWindow!
    var timer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        controls = Controls()
        settings = SettingsWindow(controls)
        controls.showSettings = { [unowned self] in self.settings.show() }
        controls.onRender = { [unowned self] in self.settings.refresh() }
        NSApp.mainMenu = mainMenu()
        // Opens on launch only while a permission is missing; Settings… opens it any time.
        if !Permission.allCases.allSatisfy(\.granted) { settings.show() }
        // A grant is made in System Settings, not here: poll so the rows change without a relaunch.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { self.settings.refresh() } }
    }
    func mainMenu() -> NSMenu {
        let bar = NSMenu(), app = NSMenu(), top = NSMenuItem()
        let s = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","); s.target = self
        let q = NSMenuItem(title: "Quit Telltale", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.addItem(s); app.addItem(.separator()); app.addItem(q)
        top.submenu = app; bar.addItem(top)
        return bar
    }
    @objc func openSettings() { settings.show() }
    /// Closing the window leaves the menu bar item running; only Quit ends the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    /// A click on the Dock icon with no window open brings Settings back.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { settings.show() }
        return true
    }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        controls.shouldTerminateNow() ? .terminateNow : .terminateLater
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)   // Dock icon and Cmd-Tab entry; Info.plist has no LSUIElement
    app.run()
}
