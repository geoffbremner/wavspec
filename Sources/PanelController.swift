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
    /// Stops the background reads of the file last asked for.
    private var ticket: ReadTicket?
    private var isClosing = false
    private(set) var shownURL: URL?

    var isVisible: Bool {
        return panel?.isVisible ?? false
    }

    /// Shows the file in three steps: the panel and playback as soon as it is open, then the plots
    /// and meters, then the zoom detail and loudness.
    func open(_ url: URL) {
        abandonReading()
        let wanted = generation
        let ticket = ReadTicket()
        self.ticket = ticket
        stopPlayback()
        shownURL = url
        let view = preparedView()
        view.showMessage("Reading \(url.lastPathComponent)...")
        show()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let opened = Result<OpenedFile, Error> { try AudioReader.open(url) }
            DispatchQueue.main.async { self?.finishOpening(url, result: opened, wanted: wanted) }
            guard case .success(let file) = opened, !ticket.isCancelled else { return }

            let display = Result<AudioData, Error> { try AudioReader.readDisplay(file, ticket: ticket) }
            DispatchQueue.main.async { self?.finishDisplay(url, result: display, wanted: wanted) }
            guard case .success(let data) = display, !ticket.isCancelled else { return }

            let deferred = Result<DeferredData, Error> { try AudioReader.readDeferred(data, ticket: ticket) }
            DispatchQueue.main.async { self?.finishDeferred(result: deferred, wanted: wanted) }
        }
    }

    private func finishOpening(_ url: URL, result: Result<OpenedFile, Error>, wanted: Int) {
        guard generation == wanted else { return }
        do {
            let file = try result.get()
            let player = try Player(url: url)
            self.player = player
            view?.showFile(file)
            player.play()
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                self?.view?.needsDisplay = true
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } catch {
            fail(url, error: error)
        }
    }

    private func finishDisplay(_ url: URL, result: Result<AudioData, Error>, wanted: Int) {
        guard generation == wanted else { return }
        do {
            view?.showData(try result.get())
        } catch {
            stopPlayback()
            fail(url, error: error)
        }
    }

    private func finishDeferred(result: Result<DeferredData, Error>, wanted: Int) {
        // On failure the placeholders stay: the rest of the panel is still good.
        guard generation == wanted, case .success(let deferred) = result else { return }
        view?.showDeferred(deferred)
    }

    private func fail(_ url: URL, error: Error) {
        // Later results for this file must not replace the message.
        abandonReading()
        view?.showMessage("Can't open \(url.lastPathComponent).\n\(error.localizedDescription)")
    }

    /// Stops any reads still running and drops whatever they have yet to deliver.
    private func abandonReading() {
        generation += 1
        ticket?.cancel()
        ticket = nil
    }

    func showMessage(_ text: String) {
        abandonReading()
        stopPlayback()
        shownURL = nil
        preparedView().showMessage(text)
        show()
    }

    func close() {
        if isClosing { return }
        isClosing = true
        defer { isClosing = false }
        abandonReading()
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
        if let panel = panel, !panel.isVisible, let screen = NSScreen.main ?? panel.screen {
            panel.setFrame(screen.visibleFrame, display: false)
        }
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
