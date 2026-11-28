import AppKit

private enum Message {
    static let nothingSelected = "Select an audio file in Finder, then press Option-Space."
    static let notAllowed = "WavSpec is not allowed to ask Finder what is selected.\n"
        + "Turn it on in System Settings > Privacy & Security > Automation > WavSpec > Finder."

    static func finderFailed(_ reason: String) -> String {
        return "Finder did not give its selection.\n\(reason)"
    }
}

/// The menu-bar item, the hotkey, and what Option-Space does.
final class AppDelegate: NSObject, NSApplicationDelegate {
    // Made up front: files opened with the app arrive before launching has finished.
    private let panel = PanelController()
    private var statusItem: NSStatusItem?
    private var hotkey: Hotkey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let hotkey = Hotkey { [weak self] in self?.toggleGlance() }
        let registered = hotkey.register()
        self.hotkey = hotkey

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "WavSpec")
        image?.isTemplate = true
        item.button?.image = image
        item.menu = makeMenu(hotkeyRefused: !registered)
        statusItem = item
    }

    private func makeMenu(hotkeyRefused: Bool) -> NSMenu {
        let menu = NSMenu()
        let glance = NSMenuItem(title: "Glance at Finder Selection",
                                action: #selector(glanceFromMenu), keyEquivalent: " ")
        glance.keyEquivalentModifierMask = [.option]
        glance.target = self
        menu.addItem(glance)
        if hotkeyRefused {
            let refused = NSMenuItem(title: "Option-Space is taken by another app",
                                     action: nil, keyEquivalent: "")
            refused.isEnabled = false
            menu.addItem(refused)
        }
        menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(title: "Quit WavSpec",
                              action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        return menu
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let first = urls.first {
            panel.open(first)
        }
    }

    @objc private func glanceFromMenu() {
        showSelection(FinderSelection.ask())
    }

    private func toggleGlance() {
        if !panel.isVisible {
            showSelection(FinderSelection.ask())
            return
        }
        // Visible: only a different file keeps the panel open.
        if case .file(let url) = FinderSelection.ask(),
           url.standardizedFileURL.path != panel.shownURL?.standardizedFileURL.path {
            panel.open(url)
        } else {
            panel.close()
        }
    }

    private func showSelection(_ result: FinderResult) {
        switch result {
        case .file(let url): panel.open(url)
        case .nothing: panel.showMessage(Message.nothingSelected)
        case .notAllowed: panel.showMessage(Message.notAllowed)
        case .failed(let reason): panel.showMessage(Message.finderFailed(reason))
        }
    }
}
