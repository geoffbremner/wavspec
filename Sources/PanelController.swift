import AppKit

private final class GlancePanel: NSPanel {
    override var canBecomeKey: Bool {
        return true
    }
}

private enum DefaultsKey {
    static let scale = "frequencyScale"
    static let floor = "spectrogramFloorDB"
}

/// The floating panel and its state.
final class PanelController: NSObject, NSWindowDelegate {
    private var panel: GlancePanel?
    private var view: GlanceView?
    private var player: Player?
    private var timer: Timer?
    /// Raised whenever what the panel shows changes, so a slow read can't replace something newer.
    private var generation = 0
    private var isClosing = false
    private(set) var shownURL: URL?

    var isVisible: Bool {
        return panel?.isVisible ?? false
    }

    func open(_ url: URL) {
        generation += 1
        let wanted = generation
        stopPlayback()
        shownURL = url
        let view = preparedView()
        view.showMessage("Reading \(url.lastPathComponent)...")
        show()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result<AudioData, Error> { try AudioReader.read(url) }
            DispatchQueue.main.async {
                guard let self = self, self.generation == wanted else { return }
                self.finishOpening(url, result: result)
            }
        }
    }

    private func finishOpening(_ url: URL, result: Result<AudioData, Error>) {
        do {
            let data = try result.get()
            let player = try Player(url: url)
            self.player = player
            view?.showData(data)
            player.play()
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                self?.view?.needsDisplay = true
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } catch {
            view?.showMessage("Can't open \(url.lastPathComponent).\n\(error.localizedDescription)")
        }
    }

    func showMessage(_ text: String) {
        generation += 1
        stopPlayback()
        shownURL = nil
        preparedView().showMessage(text)
        show()
    }

    func close() {
        if isClosing { return }
        isClosing = true
        defer { isClosing = false }
        generation += 1
        stopPlayback()
        shownURL = nil
        if let panel = panel, panel.isVisible {
            panel.orderOut(nil)
        }
        // Hands the keyboard back to the app that had it.
        NSApp.hide(nil)
    }

    func windowWillClose(_ notification: Notification) {
        close()
    }

    private func stopPlayback() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
    }

    private func show() {
        #if compiler(>=5.9)
        NSApp.activate()
        #else
        NSApp.activate(ignoringOtherApps: true)
        #endif
        panel?.makeKeyAndOrderFront(nil)
        panel?.makeFirstResponder(view)
    }

    /// The panel is made on first use, and the saved choices are read then.
    private func preparedView() -> GlanceView {
        if let view = view { return view }

        let size = NSRect(x: 0, y: 0, width: 720, height: 440)
        let panel = GlancePanel(contentRect: size,
                                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                                backing: .buffered, defer: false)
        panel.title = "WavSpec"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 420, height: 300)
        panel.delegate = self

        let view = GlanceView(frame: size)
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: DefaultsKey.scale), let scale = FrequencyScale(rawValue: saved) {
            view.scale = scale
        }
        let floor = defaults.object(forKey: DefaultsKey.floor) as? Double ?? GlanceView.defaultFloorDB
        view.floorDB = min(max(floor, GlanceView.floorRange.lowerBound), GlanceView.floorRange.upperBound)

        view.timeProvider = { [weak self] in self?.player?.currentTime ?? 0 }
        view.isPlayingProvider = { [weak self] in self?.player?.isPlaying ?? false }
        view.onPlayPause = { [weak self] in self?.player?.toggle() }
        view.onSeek = { [weak self] time in self?.player?.seek(to: time) }
        view.onScaleChanged = { scale in
            UserDefaults.standard.set(scale.rawValue, forKey: DefaultsKey.scale)
        }
        view.onFloorChanged = { floor in
            UserDefaults.standard.set(floor, forKey: DefaultsKey.floor)
        }
        view.onClose = { [weak self] in self?.close() }

        panel.contentView = view
        panel.center()
        self.panel = panel
        self.view = view
        return view
    }
}
