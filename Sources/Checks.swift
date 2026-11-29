import AppKit

/// The command-line modes: `--check` and `--icon`.
enum Checks {
    static func runCheck(audio: String, png: String, scale: FrequencyScale) -> Int32 {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: audio)

        // The time until the panel has pictures: opening and the display read.
        let opened: OpenedFile
        let data: AudioData
        let readStarted = Date()
        do {
            opened = try AudioReader.open(url)
            data = try AudioReader.readDisplay(opened, ticket: nil)
        } catch {
            print("FAIL read: \(error.localizedDescription)")
            return 1
        }
        let readMilliseconds = milliseconds(since: readStarted)
        print("read: \(data.details.detailsLine), \(data.lanes.count) lane(s), \(readMilliseconds) ms")

        let deferred: DeferredData
        let deferredStarted = Date()
        do {
            deferred = try AudioReader.readDeferred(data, ticket: nil)
        } catch {
            print("FAIL read: \(error.localizedDescription)")
            return 1
        }
        print("deferred: zoom detail and loudness, \(milliseconds(since: deferredStarted)) ms")

        var heardSomething = false
        var sawSomething = false
        for (i, lane) in data.lanes.enumerated() {
            let loudest = max(lane.highs.max() ?? 0, -(lane.lows.min() ?? 0))
            guard let picture = lane.pictures[scale],
                  let pyramid = deferred.zoomPictures[i][scale] else { continue }
            let strongest = picture.levels.max() ?? 0
            let strongestDB = Int((Double(strongest) / 255 * 140 - 140).rounded())
            if loudest > 0 { heardSomething = true }
            if strongest > 0 { sawSomething = true }
            let kind = scale == .logarithmic ? "log" : "linear"
            print("lane \(lane.name ?? "all"): \(lane.lows.count) slices, "
                    + "loudest \(String(format: "%.3f", loudest)), "
                    + "\(kind) \(picture.columns)x\(SpectrogramPicture.rows), "
                    + "detail \(pyramid[0].columns)x\(SpectrogramPicture.rows) (\(pyramid.count) levels), "
                    + "\(Int(picture.lowestHz.rounded()))-\(Int(picture.highestHz.rounded())) Hz, "
                    + "strongest \(strongestDB) dB")
        }

        // The numbers the meters show in the PNGs. For information only.
        let drawnTime = data.details.duration / 3
        for lane in data.lanes {
            let level = readoutReading(table: lane.meter, time: drawnTime)
            let clip = clipStrength(table: lane.meter, time: drawnTime) > 0 ? "on" : "off"
            print("meter \(lane.name ?? "all") at \(String(format: "%.2f", drawnTime)) s: "
                    + "peak \(readoutText(dbfs(level.peak))), rms \(readoutText(dbfs(level.rms))) dBFS, "
                    + "clip \(clip)")
        }

        print("loudness: integrated \(integratedText(deferred.loudness.integrated)) LUFS, "
                + "range \(rangeText(deferred.loudness.range)) LU")

        let player: Player
        do {
            player = try Player(url: url)
        } catch {
            print("FAIL play: \(error.localizedDescription)")
            return 1
        }
        player.volume = 0
        let started = player.play()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let reached = player.currentTime
        player.stop()
        print("play: started \(started ? "yes" : "no"), reached \(String(format: "%.2f", reached)) s")

        let view = GlanceView(frame: NSRect(x: 0, y: 0, width: 720, height: 440))
        view.scale = scale
        view.floorDB = GlanceView.defaultFloorDB
        view.fixedPlayTime = data.details.duration / 3
        // The panel as it fills in: just opened, then zoomed before the deferred read is done.
        let base = (png as NSString).deletingPathExtension
        view.showFile(opened)
        let openingPNG = base + "-opening.png"
        if !writePNG(of: view, to: openingPNG) { return 1 }
        print("draw: \(openingPNG)")

        view.showData(data)
        view.setZoom(8, centredOn: data.details.duration / 3)
        let pendingPNG = base + "-pending-zoom.png"
        if !writePNG(of: view, to: pendingPNG) { return 1 }
        print("draw: \(pendingPNG) (zoom \(zoomLabel(view.zoom)))")

        // The finished panel.
        view.setZoom(1, centredOn: data.details.duration / 3)
        view.showDeferred(deferred)
        if !writePNG(of: view, to: png) { return 1 }
        print("draw: \(png)")

        // The same panel zoomed in, around the playhead.
        view.setZoom(8, centredOn: data.details.duration / 3)
        let zoomedPNG = base + "-zoom.png"
        if !writePNG(of: view, to: zoomedPNG) { return 1 }
        print("draw: \(zoomedPNG) (zoom \(zoomLabel(view.zoom)))")

        let moved = reached > 0 || data.details.duration < 0.6
        return heardSomething && sawSomething && started && moved ? 0 : 1
    }

    private static func milliseconds(since start: Date) -> Int {
        return Int((Date().timeIntervalSince(start) * 1000).rounded())
    }

    /// Draws the view into a PNG file. Prints why if it can't.
    private static func writePNG(of view: NSView, to path: String) -> Bool {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            print("FAIL draw: no bitmap")
            return false
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let encoded = bitmap.representation(using: .png, properties: [:]) else {
            print("FAIL draw: can't make a PNG")
            return false
        }
        do {
            try encoded.write(to: URL(fileURLWithPath: path))
        } catch {
            print("FAIL draw: \(error.localizedDescription)")
            return false
        }
        return true
    }

    // MARK: - Icon

    // Open question (product spec 7.2, UNCONFIRMED DIGIT): the green part may be 0.96, not 0.86.
    private static let iconTeal = NSColor(deviceRed: 0.38, green: 0.86, blue: 0.80, alpha: 1)
    private static let iconBlue = NSColor(deviceRed: 0.10, green: 0.13, blue: 0.22, alpha: 1)
    private static let iconBars: [CGFloat] = [0.22, 0.48, 0.80, 0.56, 0.34, 0.64, 0.26]

    static func writeIcons(folder: String) -> Int32 {
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for points in [16, 32, 128, 256, 512] {
                for factor in [1, 2] {
                    let suffix = factor == 2 ? "@2x" : ""
                    let name = "icon_\(points)x\(points)\(suffix).png"
                    guard let encoded = iconPNG(pixels: points * factor) else {
                        print("FAIL icon: can't draw \(name)")
                        return 1
                    }
                    try encoded.write(to: directory.appendingPathComponent(name))
                }
            }
        } catch {
            print("FAIL icon: \(error.localizedDescription)")
            return 1
        }
        return 0
    }

    private static func iconPNG(pixels: Int) -> Data? {
        guard let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        let side = CGFloat(pixels)
        bitmap.size = NSSize(width: side, height: side)
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSRect(x: 0, y: 0, width: side, height: side).fill(using: .clear)

        let tile = NSRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * 0.09, dy: side * 0.09)
        iconBlue.setFill()
        NSBezierPath(roundedRect: tile, xRadius: side * 0.19, yRadius: side * 0.19).fill()

        iconTeal.setFill()
        let start = tile.minX + 0.14 * tile.width
        let step = 0.72 * tile.width / CGFloat(iconBars.count)
        for (i, value) in iconBars.enumerated() {
            let barHeight = tile.height * 0.72 * value
            let bar = NSRect(x: start + CGFloat(i) * step + 0.2 * step, y: tile.midY - barHeight / 2,
                             width: 0.6 * step, height: barHeight)
            NSBezierPath(roundedRect: bar, xRadius: 0.3 * step, yRadius: 0.3 * step).fill()
        }

        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }
}
