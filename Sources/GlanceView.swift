import AppKit

/// Where everything goes, worked out from the view's size.
private struct Layout {
    let plot: NSRect
    let waveformArea: NSRect
    let spectrogramArea: NSRect
    let waveformRows: [NSRect]
    let spectrogramRows: [NSRect]
    let meterBars: [NSRect]
    let meterScale: NSRect
    /// The peak and RMS numbers, above and below each meter bar.
    let peakReadouts: [NSRect]
    let rmsReadouts: [NSRect]
    let loudnessBox: NSRect

    init(bounds: NSRect, laneCount: Int) {
        let width = bounds.width
        let height = bounds.height
        let plot = NSRect(x: 16, y: 64, width: max(1, width - 184), height: max(1, height - 104))
        let waveformHeight = max(0, (plot.height - 12) / 3)
        let waveform = NSRect(x: plot.minX, y: plot.minY, width: plot.width, height: waveformHeight)
        let spectrogramTop = waveform.maxY + 12
        let spectrogram = NSRect(x: plot.minX, y: spectrogramTop, width: plot.width,
                                 height: max(0, plot.maxY - spectrogramTop))
        self.plot = plot
        waveformArea = waveform
        spectrogramArea = spectrogram
        waveformRows = Layout.split(waveform, count: laneCount, gap: 4)
        spectrogramRows = Layout.split(spectrogram, count: laneCount, gap: 6)
        // Each bar spans the whole meter column; a single lane uses the L position.
        let bars = [width - 138, width - 103].prefix(laneCount).map { (x: CGFloat) -> NSRect in
            return NSRect(x: x, y: plot.minY, width: 11, height: plot.height)
        }
        meterBars = bars
        peakReadouts = bars.map { (bar: NSRect) -> NSRect in
            return NSRect(x: bar.midX - 17, y: plot.minY - 12, width: 34, height: 11)
        }
        rmsReadouts = bars.map { (bar: NSRect) -> NSRect in
            return NSRect(x: bar.midX - 17, y: plot.maxY + 1, width: 34, height: 11)
        }
        meterScale = NSRect(x: width - 127, y: plot.minY, width: 24, height: plot.height)
        loudnessBox = NSRect(x: width - 76, y: plot.minY, width: 60, height: min(106, plot.height))
    }

    private static func split(_ area: NSRect, count: Int, gap: CGFloat) -> [NSRect] {
        let rowHeight = max(0, (area.height - gap * CGFloat(count - 1)) / CGFloat(count))
        return (0..<count).map { (i: Int) -> NSRect in
            return NSRect(x: area.minX, y: area.minY + CGFloat(i) * (rowHeight + gap),
                          width: area.width, height: rowHeight)
        }
    }
}

private enum Colour {
    static let surround = NSColor(white: 0.27, alpha: 1)
    static let backing = NSColor.black
    static let lightGrey = NSColor(white: 0.66, alpha: 1)
    /// Waveform bars not yet played, and played.
    static let waveform = NSColor(deviceRed: 0.30, green: 0.70, blue: 0.68, alpha: 1)
    static let waveformPlayed = NSColor(deviceRed: 0.30, green: 0.58, blue: 1.00, alpha: 1)
    static let mark = NSColor(white: 1, alpha: 0.35)
    /// Waveform dBFS guide lines.
    static let guide = NSColor(white: 1, alpha: 0.10)
    static let outline = NSColor(white: 0, alpha: 0.7)
    /// The peak readout: bright amber, easy to read on the grey surround.
    static let peakReadout = NSColor(deviceRed: 1.00, green: 0.78, blue: 0.20, alpha: 1)
    /// Behind the peak readout for a few seconds after a clip.
    static let clip = NSColor(deviceRed: 0.86, green: 0.16, blue: 0.16, alpha: 1)
    /// Darker than the surround, but not black: black is only for plots.
    static let loudnessBox = NSColor(white: 0.20, alpha: 1)

    /// Five evenly spaced stops across the spectrogram's 90 dB window.
    static let stops: [[Double]] = [
        [0.00, 0.00, 0.03],
        [0.04, 0.12, 0.40],
        [0.07, 0.38, 0.72],
        [0.22, 0.76, 0.76],
        [0.88, 1.00, 0.96]
    ]
}

/// The waveform scale's marks, from the top of a row toward its middle.
private let waveformMarks = [0, -1, -2, -3, -4, -6, -8, -10, -12, -15, -18, -24, -30, -40]
/// The order in which the marks are offered a label.
private let waveformLabelOrder = [0, -6, -12, -3, -18, -24, -30, -1, -2, -4, -8, -10, -15, -40]

/// One label of the waveform scale: which mark, on which half of its row, and its centre.
private struct ScaleLabel {
    let dB: Int
    let top: Bool
    let centre: CGFloat
}

/// Where a waveform of this level reaches, above or below the middle of its row.
private func waveformPosition(_ dB: Int, top: Bool, in row: NSRect) -> CGFloat {
    // 0 dBFS is exactly the row's edge, whatever floating point makes of the middle.
    if dB == 0 { return top ? row.minY : row.maxY }
    let reach = CGFloat(pow(10, Double(dB) / 20)) * row.height / 2
    return top ? row.midY - reach : row.midY + reach
}

/// The y of the 1 pt tick and guide line at a position.
private func waveformLineY(_ position: CGFloat, in row: NSRect) -> CGFloat {
    return min(position.rounded(), row.maxY - 1)
}

/// The labels of each row. All top halves are placed first, then the bottom halves
/// take marks their row has not labelled yet. No two labels in any row come too close.
private func waveformScaleLabels(rows: [NSRect]) -> [[ScaleLabel]] {
    var labels = [[ScaleLabel]](repeating: [], count: rows.count)
    var centres: [CGFloat] = []
    for top in [true, false] {
        for (i, row) in rows.enumerated() {
            // Half a point of slack at the row's edge.
            let lowest = top ? row.minY - 0.5 : row.midY + 5
            let highest = top ? row.midY - 5 : row.maxY + 0.5
            for dB in waveformLabelOrder {
                if labels[i].contains(where: { $0.dB == dB }) { continue }
                let centre = waveformPosition(dB, top: top, in: row)
                if centre < lowest || centre > highest { continue }
                if !centres.allSatisfy({ abs($0 - centre) >= 9 }) { continue }
                labels[i].append(ScaleLabel(dB: dB, top: top, centre: centre))
                centres.append(centre)
            }
        }
    }
    return labels
}

private func dBLabel(_ dB: Int) -> String {
    return dB < 0 ? "\u{2212}\(-dB)" : "\(dB)"
}

/// RGB bytes for each stored level, for the window starting at `floorDB`.
private func colourTable(floorDB: Double) -> [[UInt8]] {
    return (0..<256).map { (byte: Int) -> [UInt8] in
        let dB = -140 + Double(byte) / 255 * 140
        let place = min(max((dB - floorDB) / 90, 0), 1) * 4
        let index = min(3, Int(place))
        let f = place - Double(index)
        return (0..<3).map { (part: Int) -> UInt8 in
            let value = Colour.stops[index][part] * (1 - f) + Colour.stops[index + 1][part] * f
            return UInt8((value * 255).rounded())
        }
    }
}

/// `4×`, or `5.7×` when not within 0.05 of a whole number.
func zoomLabel(_ zoom: Double) -> String {
    return String(format: abs(zoom - zoom.rounded()) <= 0.05 ? "%.0f\u{00D7}" : "%.1f\u{00D7}", zoom)
}

/// The picture, or just its columns `firstColumn...lastColumn`, in colour.
private func spectrogramImage(_ picture: SpectrogramPicture, table: [[UInt8]],
                              firstColumn: Int = 0, lastColumn: Int? = nil) -> NSImage? {
    let columns = (lastColumn ?? picture.columns - 1) - firstColumn + 1
    let rows = SpectrogramPicture.rows
    var pixels = [UInt8](repeating: 0, count: columns * rows * 3)
    for row in 0..<rows {
        for column in 0..<columns {
            let colour = table[Int(picture.levels[row * picture.columns + firstColumn + column])]
            let i = row * columns + column
            pixels[i * 3] = colour[0]
            pixels[i * 3 + 1] = colour[1]
            pixels[i * 3 + 2] = colour[2]
        }
    }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
          let image = CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 24,
                              bytesPerRow: columns * 3, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: true,
                              intent: .defaultIntent) else { return nil }
    return NSImage(cgImage: image, size: NSSize(width: columns, height: rows))
}

private func fill(_ rect: NSRect, _ colour: NSColor) {
    colour.setFill()
    rect.fill(using: .sourceOver)
}

private func attributes(font: NSFont, colour: NSColor, alignment: NSTextAlignment = .left,
                        lineBreak: NSLineBreakMode = .byWordWrapping) -> [NSAttributedString.Key: Any] {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakMode = lineBreak
    return [.font: font, .foregroundColor: colour, .paragraphStyle: style]
}

/// White text over a dark edge, readable over both dark and bright parts of a picture.
private func drawOutlined(_ text: String, at point: NSPoint, font: NSFont) {
    let string = text as NSString
    let edge = attributes(font: font, colour: Colour.outline)
    for dx in -1...1 {
        for dy in -1...1 where dx != 0 || dy != 0 {
            string.draw(at: NSPoint(x: point.x + CGFloat(dx), y: point.y + CGFloat(dy)), withAttributes: edge)
        }
    }
    string.draw(at: point, withAttributes: attributes(font: font, colour: .white))
}

/// Which part of which pyramid level a cropped spectrogram image holds.
private struct CropKey: Equatable {
    let level: Int
    let first: Int
    let last: Int
}

/// The one custom view: all drawing, keys, clicks, scrolls and pinches.
final class GlanceView: NSView {
    static let defaultFloorDB = -120.0
    static let floorRange: ClosedRange<Double> = -140.0 ... -80.0

    private(set) var message: String?
    /// The file shown, from the moment it is open.
    private(set) var file: OpenedFile?
    /// Its plots and meters. Missing until the display read is done.
    private(set) var data: AudioData?
    /// Its zoom detail and loudness. Missing until the deferred read is done.
    private(set) var deferred: DeferredData?
    var scale = FrequencyScale.logarithmic {
        didSet { rebuildImages() }
    }
    var floorDB = GlanceView.defaultFloorDB {
        didSet { rebuildImages() }
    }
    /// Set by `--check` to hold the playhead still.
    var fixedPlayTime: Double?

    var timeProvider: (() -> Double)?
    var isPlayingProvider: (() -> Bool)?
    var onPlayPause: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onScaleChanged: ((FrequencyScale) -> Void)?
    var onFloorChanged: ((Double) -> Void)?
    var onClose: (() -> Void)?

    /// One picture per lane, remade only when the file, scale or floor changes.
    private var images: [NSImage?] = []
    private var table: [[UInt8]] = []
    /// Per lane index, the last zoomed crop drawn. Emptied along with `images`.
    private var crops: [Int: (key: CropKey, image: NSImage?)] = [:]

    /// The part of the file shown. Not saved; every new file starts at 1×.
    private var timeWindow = TimeWindow(duration: 1, frameCount: 1)
    /// Whether a zoomed view scrolls with playback. Panning turns it off.
    private var follow = true
    private var isDragging = false

    var zoom: Double {
        return timeWindow.zoom
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        appearance = NSAppearance(named: .darkAqua)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var isFlipped: Bool {
        return true
    }

    override var acceptsFirstResponder: Bool {
        return true
    }

    func showMessage(_ text: String) {
        message = text
        file = nil
        data = nil
        deferred = nil
        rebuildImages()
    }

    /// A newly opened file, before anything has been read from it. It starts at 1×.
    func showFile(_ newFile: OpenedFile) {
        message = nil
        file = newFile
        data = nil
        deferred = nil
        timeWindow = TimeWindow(duration: newFile.details.duration, frameCount: newFile.details.frameCount)
        follow = true
        isDragging = false
        rebuildImages()
    }

    /// The plots and meters of the file shown. The user may have zoomed already, so the window stays.
    func showData(_ newData: AudioData) {
        data = newData
        rebuildImages()
    }

    func showDeferred(_ newDeferred: DeferredData) {
        deferred = newDeferred
        // Crops made from the overview give way to ones from the detail.
        crops = [:]
        needsDisplay = true
    }

    /// Used by `--check` to draw a zoomed panel.
    func setZoom(_ z: Double, centredOn time: Double) {
        timeWindow.setZoom(z, anchorTime: time, anchorFraction: 0.5)
        needsDisplay = true
    }

    private func rebuildImages() {
        crops = [:]
        if let data = data {
            table = colourTable(floorDB: floorDB)
            images = data.lanes.map { (lane: Lane) -> NSImage? in
                return lane.pictures[scale].flatMap { spectrogramImage($0, table: table) }
            }
        } else {
            images = []
        }
        needsDisplay = true
    }

    private var playTime: Double {
        return fixedPlayTime ?? timeProvider?() ?? 0
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        // Makes system colours come out dark, in a window and in --check alike.
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.drawContents()
        }
    }

    private func drawContents() {
        fill(bounds, Colour.surround)
        if let message = message {
            drawMessage(message)
            return
        }
        guard let file = file else { return }
        let laneCount = file.laneNames.count
        let layout = Layout(bounds: bounds, laneCount: laneCount)
        let time = playTime
        let duration = file.details.duration
        if follow && !isDragging && timeWindow.zoom > 1 && (isPlayingProvider?() ?? false) {
            timeWindow.follow(playTime: time)
        }

        drawHeader(file)

        let backing = layout.waveformArea.insetBy(dx: 0, dy: -4)
        if let data = data {
            drawPlots(data, layout: layout, backing: backing, time: time, duration: duration)
        } else {
            drawPendingPlots(layout: layout, laneCount: laneCount)
        }
        drawLoudness(deferred?.loudness, in: layout.loudnessBox)

        if timeWindow.zoom > 1 {
            drawPositionBar(layout: layout)
        }

        let playTimeShown = min(max(time, 0), duration)
        // At 1× the whole file is in the window, whatever rounding says about its ends.
        if data != nil && (timeWindow.zoom == 1 || timeWindow.contains(playTimeShown)) {
            let fraction = min(max(timeWindow.fraction(of: playTimeShown), 0), 1)
            let playheadX = (layout.plot.minX + layout.plot.width * CGFloat(fraction)).rounded()
            fill(NSRect(x: playheadX, y: backing.minY, width: 1, height: backing.height), .white)
            fill(NSRect(x: playheadX, y: layout.spectrogramArea.minY,
                        width: 1, height: layout.spectrogramArea.height), .white)
        }

        drawFooter(played: time, duration: duration)
    }

    /// The waveforms, spectrograms and meters, with their scales.
    private func drawPlots(_ data: AudioData, layout: Layout, backing: NSRect, time: Double, duration: Double) {
        let scaleLabels = waveformScaleLabels(rows: layout.waveformRows)
        Colour.backing.setFill()
        NSBezierPath(roundedRect: backing, xRadius: 4, yRadius: 4).fill()
        // Before the bars, so that they show only on the black.
        drawWaveformGuides(rows: layout.waveformRows, labels: scaleLabels)

        for (i, lane) in data.lanes.enumerated() {
            drawWaveform(lane, in: layout.waveformRows[i], time: min(max(time, 0), duration))
            drawSpectrogram(lane, index: i, in: layout.spectrogramRows[i])
        }
        drawWaveformScale(rows: layout.waveformRows, labels: scaleLabels, layout: layout)
        for (i, bar) in layout.meterBars.enumerated() {
            drawMeter(data.lanes[i].meter, in: bar, time: time)
            drawMeterReadout(data.lanes[i].meter, peakBox: layout.peakReadouts[i],
                             rmsBox: layout.rmsReadouts[i], time: time)
        }
        drawMeterScale(layout: layout, laneCount: data.lanes.count)
    }

    /// Before the file has been read: no black, which would mean "nothing there".
    private func drawPendingPlots(layout: Layout, laneCount: Int) {
        let style = attributes(font: .systemFont(ofSize: 13), colour: .secondaryLabelColor, alignment: .center)
        let plot = layout.plot
        ("Reading..." as NSString).draw(
            in: NSRect(x: plot.minX, y: (plot.midY - 8).rounded(), width: plot.width, height: 18),
            withAttributes: style)
        for bar in layout.meterBars {
            fill(bar, Colour.lightGrey)
        }
        drawMeterScale(layout: layout, laneCount: laneCount)
    }

    private func drawMessage(_ text: String) {
        let style = attributes(font: .systemFont(ofSize: 13), colour: .secondaryLabelColor)
        let width = max(1, bounds.width - 48)
        let needed = (text as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: .usesLineFragmentOrigin, attributes: style)
        let height = needed.height.rounded(.up)
        let box = NSRect(x: 24, y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
        (text as NSString).draw(in: box, withAttributes: style)
    }

    private func drawHeader(_ file: OpenedFile) {
        let width = max(1, bounds.width - 32)
        (file.url.lastPathComponent as NSString).draw(
            in: NSRect(x: 16, y: 14, width: width, height: 20),
            withAttributes: attributes(font: .systemFont(ofSize: 14, weight: .semibold), colour: .labelColor,
                                       alignment: .center, lineBreak: .byTruncatingMiddle))
        (file.details.detailsLine as NSString).draw(
            in: NSRect(x: 16, y: 36, width: width, height: 16),
            withAttributes: attributes(font: .systemFont(ofSize: 11), colour: .secondaryLabelColor,
                                       alignment: .center, lineBreak: .byTruncatingTail))
    }

    /// One bar per point. The bars sit on a grid counted from time 0, so a bar keeps its
    /// contents while the view scrolls and only moves by whole points.
    private func drawWaveform(_ lane: Lane, in row: NSRect, time: Double) {
        let columns = Int(row.width.rounded(.down))
        let slices = lane.lows.count
        if columns > 0 && slices > 0 {
            let visibleSlices = Double(slices) / timeWindow.zoom
            let columnTime = timeWindow.span / Double(columns)
            let firstBar = Int((timeWindow.start / columnTime).rounded(.down))
            // A whole number of points: 0 or -1.
            let shift = ((Double(firstBar) * columnTime - timeWindow.start) / columnTime).rounded()
            let playedBars = Int((time / columnTime).rounded())
            for k in 0...columns {
                let bar = firstBar + k
                let x = row.minX + CGFloat(k) + CGFloat(shift)
                if x < row.minX || x >= row.minX + CGFloat(columns) { continue }
                // Multiplied before dividing, so that at 1× this is exact.
                var first = Int((Double(bar) * visibleSlices / Double(columns)).rounded(.down))
                if first > slices - 1 { continue }
                var last = Int((Double(bar + 1) * visibleSlices / Double(columns)).rounded(.down)) - 1
                last = min(max(first, last), slices - 1)
                first = max(first, 0)
                var low: Float = 0
                var high: Float = 0
                for slice in first...last {
                    low = min(low, lane.lows[slice])
                    high = max(high, lane.highs[slice])
                }
                low = max(low, -1)
                high = min(high, 1)
                let top = row.midY - CGFloat(high) * row.height / 2
                let bottom = row.midY - CGFloat(low) * row.height / 2
                fill(NSRect(x: x, y: top, width: 1, height: max(1, bottom - top)),
                     bar < playedBars ? Colour.waveformPlayed : Colour.waveform)
            }
        }
        drawLaneName(lane.name, in: row)
    }

    private func drawSpectrogram(_ lane: Lane, index: Int, in row: NSRect) {
        guard let picture = lane.pictures[scale], row.height > 0 else { return }
        if timeWindow.zoom == 1 {
            // respectFlipped keeps row 0 at the top.
            images[index]?.draw(in: row, from: .zero, operation: .copy, fraction: 1, respectFlipped: true,
                                hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
        } else {
            drawZoomedSpectrogram(lane, index: index, in: row)
        }
        drawMarks(picture, in: row)
        drawLaneName(lane.name, in: row)
    }

    private func drawZoomedSpectrogram(_ lane: Lane, index: Int, in row: NSRect) {
        // Until the zoom detail arrives, the overview is cropped instead: softer, but in place.
        guard let overview = lane.pictures[scale] else { return }
        let pyramid = deferred?.zoomPictures[index][scale] ?? [overview]
        guard let detail = pyramid.first else { return }
        // The finest level with no more than two visible columns per point.
        let widest = 2 * Double(Int(row.width))
        let level = pyramid.firstIndex { (picture: SpectrogramPicture) -> Bool in
            return Double(picture.columns) / timeWindow.zoom <= widest
        } ?? pyramid.count - 1
        let picture = pyramid[level]

        let secondsPerColumn = timeWindow.duration * pow(2, Double(level)) / Double(detail.columns)
        let leftColumn = timeWindow.start / secondsPerColumn
        let rightColumn = (timeWindow.start + timeWindow.span) / secondsPerColumn
        let first = min(max(0, Int(leftColumn.rounded(.down))), picture.columns - 1)
        let last = min(picture.columns - 1, max(first, Int(rightColumn.rounded(.up)) - 1))

        let key = CropKey(level: level, first: first, last: last)
        let image: NSImage?
        if let cached = crops[index], cached.key == key {
            image = cached.image
        } else {
            image = spectrogramImage(picture, table: table, firstColumn: first, lastColumn: last)
            crops[index] = (key: key, image: image)
        }
        // The fractional source rect scrolls smoothly while the columns stay fixed in time.
        let source = NSRect(x: CGFloat(leftColumn - Double(first)), y: 0,
                            width: CGFloat(rightColumn - leftColumn), height: CGFloat(SpectrogramPicture.rows))
        image?.draw(in: row, from: source, operation: .copy, fraction: 1, respectFlipped: true,
                    hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
    }

    /// Where the window sits in the file, in the gap above the spectrograms.
    private func drawPositionBar(layout: Layout) {
        let plot = layout.plot
        let y = layout.waveformArea.maxY + 6
        fill(NSRect(x: plot.minX, y: y, width: plot.width, height: 3), NSColor(white: 1, alpha: 0.15))
        let left = plot.minX + plot.width * CGFloat(timeWindow.start / timeWindow.duration)
        let right = plot.minX + plot.width * CGFloat((timeWindow.start + timeWindow.span) / timeWindow.duration)
        let width = max(2, right - left)
        fill(NSRect(x: min(left, plot.maxX - width), y: y, width: width, height: 3),
             NSColor(white: 1, alpha: 0.6))
    }

    private func drawMarks(_ picture: SpectrogramPicture, in row: NSRect) {
        let font = NSFont.systemFont(ofSize: 9, weight: .medium)
        let highestTop = row.minY + 1
        let lowestTop = row.maxY - 12
        var placed: [CGFloat] = []    // label tops
        var previousTopMark: CGFloat?

        for mark in marks(scale: scale, lowest: picture.lowestHz, highest: picture.highestHz) {
            let h = height(of: mark.hz, scale: scale, lowest: picture.lowestHz, highest: picture.highestHz)
            let y = row.maxY - CGFloat(h) * row.height
            let natural = y - 6
            var labelTop = natural
            var hasLabel = true
            if mark.isTop {
                labelTop = min(max(natural, highestTop), lowestTop)
                if let previous = previousTopMark {
                    labelTop = max(labelTop, previous + 10)
                }
                hasLabel = labelTop <= lowestTop
            } else {
                let fits = natural >= highestTop && natural <= lowestTop
                    && placed.allSatisfy { abs($0 - natural) >= 10 }
                if !fits { continue }
            }
            fill(NSRect(x: row.minX, y: min(y, row.maxY - 1), width: 5, height: 1), Colour.mark)
            if hasLabel {
                drawOutlined(markLabel(mark.hz), at: NSPoint(x: row.minX + 8, y: labelTop), font: font)
                placed.append(labelTop)
                if mark.isTop { previousTopMark = labelTop }
            }
        }
    }

    private func drawLaneName(_ name: String?, in row: NSRect) {
        guard let name = name else { return }
        let font = NSFont.systemFont(ofSize: 9, weight: .bold)
        let width = (name as NSString).size(withAttributes: [.font: font]).width
        drawOutlined(name, at: NSPoint(x: row.maxX - 4 - width, y: row.minY + 2), font: font)
    }

    /// A faint line across each row at every labelled level but 0, on both halves.
    private func drawWaveformGuides(rows: [NSRect], labels: [[ScaleLabel]]) {
        for (i, row) in rows.enumerated() {
            for label in labels[i] where label.dB != 0 {
                for top in [true, false] {
                    let y = waveformLineY(waveformPosition(label.dB, top: top, in: row), in: row)
                    fill(NSRect(x: row.minX, y: y, width: row.width, height: 1), Colour.guide)
                }
            }
        }
    }

    /// Ticks and labels just right of the waveform rows.
    private func drawWaveformScale(rows: [NSRect], labels: [[ScaleLabel]], layout: Layout) {
        let style = attributes(font: .systemFont(ofSize: 8), colour: .secondaryLabelColor,
                               lineBreak: .byClipping)
        let x = layout.plot.maxX
        for (i, row) in rows.enumerated() {
            let labelled = waveformMarks.filter { (dB: Int) -> Bool in
                return labels[i].contains { $0.dB == dB }
            }
            let others = waveformMarks.filter { !labelled.contains($0) }
            for top in [true, false] {
                var drawn: [CGFloat] = []    // tick positions on this half
                for dB in labelled + others {
                    let position = waveformPosition(dB, top: top, in: row)
                    let isLabelled = labelled.contains(dB)
                    // A short tick is left out where it would crowd the middle or another tick.
                    if !isLabelled && (abs(position - row.midY) < 2
                        || !drawn.allSatisfy({ abs($0 - position) >= 2 })) { continue }
                    fill(NSRect(x: x, y: waveformLineY(position, in: row),
                                width: isLabelled ? 4 : 2, height: 1), .secondaryLabelColor)
                    drawn.append(position)
                }
            }
            for label in labels[i] {
                (dBLabel(label.dB) as NSString).draw(
                    in: NSRect(x: x + 6, y: label.centre - 5, width: 20, height: 10), withAttributes: style)
            }
        }
    }

    /// 0 to -60 dBFS, linear in dB like the bars: ticks beside each bar, a label every 6 dB.
    private func drawMeterScale(layout: Layout, laneCount: Int) {
        let strip = layout.meterScale
        let style = attributes(font: .systemFont(ofSize: 8), colour: .secondaryLabelColor,
                               alignment: .center, lineBreak: .byClipping)
        let perDB = strip.height / 60
        var previousCentre: CGFloat?
        for n in 0...60 {
            let width: CGFloat
            if n % 6 == 0 {
                width = 4
            } else if n % 3 == 0 {
                width = 3
            } else if perDB >= 3 {
                width = 2
            } else {
                continue
            }
            let y = strip.minY + CGFloat(n) * perDB
            let tickY = min(y.rounded(), strip.maxY - 1)
            fill(NSRect(x: strip.minX, y: tickY, width: width, height: 1), .secondaryLabelColor)
            if laneCount == 2 {
                fill(NSRect(x: strip.maxX - width, y: tickY, width: width, height: 1), .secondaryLabelColor)
            }
            if n % 6 != 0 { continue }
            if let previous = previousCentre, y - previous < 10 { continue }
            (dBLabel(-n) as NSString).draw(
                in: NSRect(x: strip.minX, y: y - 5, width: strip.width, height: 10), withAttributes: style)
            previousCentre = y
        }
    }

    private func drawMeter(_ table: MeterTable, in bar: NSRect, time: Double) {
        let level = reading(table: table, time: time)
        fill(bar, Colour.lightGrey)
        let rmsHeight = CGFloat(meterHeight(dbfs(level.rms))) * bar.height
        fill(NSRect(x: bar.minX, y: bar.maxY - rmsHeight, width: bar.width, height: rmsHeight),
             .controlAccentColor)
        let peakY = bar.maxY - CGFloat(meterHeight(dbfs(level.peak))) * bar.height
        let tickTop = max(bar.minY, min(peakY - 1, bar.maxY - 2))
        fill(NSRect(x: bar.minX, y: tickTop, width: bar.width, height: 2), .white)
    }

    /// The meter's two values as numbers, bold, changing once a second: peak in amber, RMS in the fill's colour.
    /// For a few seconds after a clip, following the playhead, the peak is white on red, fading back to amber.
    private func drawMeterReadout(_ table: MeterTable, peakBox: NSRect, rmsBox: NSRect, time: Double) {
        let level = readoutReading(table: table, time: time)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold)
        var peakColour = Colour.peakReadout
        let strength = CGFloat(clipStrength(table: table, time: time))
        if strength > 0 {
            Colour.clip.withAlphaComponent(strength).setFill()
            NSBezierPath(roundedRect: peakBox, xRadius: 3, yRadius: 3).fill()
            peakColour = NSColor.white.blended(withFraction: 1 - strength, of: Colour.peakReadout) ?? .white
        }
        (readoutText(dbfs(level.peak)) as NSString).draw(
            in: peakBox, withAttributes: attributes(font: font, colour: peakColour, alignment: .center,
                                                    lineBreak: .byClipping))
        (readoutText(dbfs(level.rms)) as NSString).draw(
            in: rmsBox, withAttributes: attributes(font: font, colour: .controlAccentColor, alignment: .center,
                                                   lineBreak: .byClipping))
    }

    /// The whole file's integrated loudness and loudness range, in a small box of their own.
    /// `nil` while they are still being measured.
    private func drawLoudness(_ loudness: Loudness?, in box: NSRect) {
        Colour.loudnessBox.setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()

        let title = NSFont.systemFont(ofSize: 8, weight: .semibold)
        let caption = NSFont.systemFont(ofSize: 8)
        let value = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        let pending = "\u{2026}"
        let valueColour: NSColor = loudness == nil ? .secondaryLabelColor : .labelColor
        let integrated = loudness.map { integratedText($0.integrated) } ?? pending
        let range = loudness.map { rangeText($0.range) } ?? pending
        // Each line's offset from the top of the box, and its height.
        let lines: [(CGFloat, CGFloat, String, NSFont, NSColor)] = [
            (6, 10, "LOUDNESS", title, .secondaryLabelColor),
            (22, 10, "Integrated", caption, .secondaryLabelColor),
            (33, 16, integrated, value, valueColour),
            (49, 10, "LUFS", caption, .secondaryLabelColor),
            (65, 10, "Range", caption, .secondaryLabelColor),
            (76, 16, range, value, valueColour),
            (92, 10, "LU", caption, .secondaryLabelColor)
        ]
        // A very short box must not spill its text below.
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: box).addClip()
        for (offset, height, text, font, colour) in lines {
            (text as NSString).draw(
                in: NSRect(x: box.minX + 2, y: box.minY + offset, width: box.width - 4, height: height),
                withAttributes: attributes(font: font, colour: colour, alignment: .center,
                                           lineBreak: .byClipping))
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawFooter(played: Double, duration: Double) {
        let style = attributes(font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                               colour: .secondaryLabelColor)
        let y = bounds.height - 28
        var times = "\(formatLength(played)) / \(formatLength(duration))"
        if timeWindow.zoom > 1 {
            times += "    " + zoomLabel(timeWindow.zoom)
        }
        (times as NSString).draw(at: NSPoint(x: 16, y: y), withAttributes: style)

        let other = scale == .logarithmic ? "linear" : "log"
        let keys = "Space: play    ← →: skip 5 s    \u{2212} +: sensitivity (\u{2212}\(Int(-floorDB)) dB)"
            + "    L: \(other)"
        // The longest hint that fits, if either does.
        for hint in [keys + "    ↑ ↓: zoom    Esc: close", keys + "    Esc: close"] {
            let width = (hint as NSString).size(withAttributes: style).width
            if width + 140 < bounds.width {
                (hint as NSString).draw(at: NSPoint(x: bounds.width - 16 - width, y: y), withAttributes: style)
                break
            }
        }
    }

    // MARK: - Input

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: playOrPause()
        case 123: skip(by: -5)
        case 124: skip(by: 5)
        case 126: zoomFromKey(to: timeWindow.zoom * 2)   // Up
        case 125: zoomFromKey(to: timeWindow.zoom / 2)   // Down
        case 29: zoomFromKey(to: 1)                      // 0
        case 24, 69: changeFloor(by: -10)                // = and keypad +: more sensitive
        case 27, 78: changeFloor(by: 10)                 // - and keypad -: less sensitive
        case 37:
            scale = scale.toggled
            onScaleChanged?(scale)
        case 53: onClose?()
        default:
            super.keyDown(with: event)
            return
        }
        needsDisplay = true
    }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }

    private func changeFloor(by step: Double) {
        let range = GlanceView.floorRange
        floorDB = min(max(floorDB + step, range.lowerBound), range.upperBound)
        onFloorChanged?(floorDB)
    }

    private func playOrPause() {
        follow = true
        onPlayPause?()
        if isPlayingProvider?() ?? false {
            reveal(playTime)
        }
    }

    private func skip(by seconds: Double) {
        follow = true
        // The seek goes through `onSeek`, so the target is worked out here too.
        let target = playTime + seconds
        onSeek?(target)
        reveal(min(max(target, 0), timeWindow.duration))
    }

    /// Centres the window on `time` if it is off screen.
    private func reveal(_ time: Double) {
        if !timeWindow.contains(time) {
            timeWindow.centre(on: time)
        }
    }

    /// Zooms around the playhead if it is on screen, else around the middle.
    private func zoomFromKey(to zoom: Double) {
        let time = playTime
        if timeWindow.contains(time) {
            timeWindow.setZoom(zoom, anchorTime: time, anchorFraction: timeWindow.fraction(of: time))
        } else {
            timeWindow.setZoom(zoom, anchorTime: timeWindow.time(atFraction: 0.5), anchorFraction: 0.5)
        }
    }

    /// Zooms so that the time under the pointer stays there.
    private func zoomAtPointer(to zoom: Double, event: NSEvent) {
        guard let file = file else { return }
        let x = convert(event.locationInWindow, from: nil).x
        let plot = Layout(bounds: bounds, laneCount: file.laneNames.count).plot
        let fraction = min(max(Double((x - plot.minX) / plot.width), 0), 1)
        timeWindow.setZoom(zoom, anchorTime: timeWindow.time(atFraction: fraction), anchorFraction: fraction)
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        zoomAtPointer(to: timeWindow.zoom * (1 + Double(event.magnification)), event: event)
    }

    /// With Command, zooms at the pointer. Without, pans a zoomed view.
    override func scrollWheel(with event: NSEvent) {
        guard let file = file else {
            super.scrollWheel(with: event)
            return
        }
        let precise = event.hasPreciseScrollingDeltas
        if event.modifierFlags.contains(.command) {
            let rate = precise ? 0.01 : 0.1
            zoomAtPointer(to: timeWindow.zoom * exp(Double(event.scrollingDeltaY) * rate), event: event)
            return
        }
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        var delta = abs(dx) >= abs(dy) ? dx : dy
        if !precise { delta *= 10 }
        // Events with no movement must not stop the follow.
        guard timeWindow.zoom > 1, delta != 0 else { return }
        let plot = Layout(bounds: bounds, laneCount: file.laneNames.count).plot
        // The audio moves with the fingers.
        timeWindow.pan(bySeconds: -Double(delta / plot.width) * timeWindow.span)
        follow = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        seek(to: event)
    }

    override func mouseDragged(with event: NSEvent) {
        seek(to: event)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
        follow = true
        needsDisplay = true
    }

    /// Only the horizontal position counts, anywhere in the view.
    private func seek(to event: NSEvent) {
        guard let file = file else { return }
        let x = convert(event.locationInWindow, from: nil).x
        let plot = Layout(bounds: bounds, laneCount: file.laneNames.count).plot
        let time = timeWindow.time(atFraction: Double((x - plot.minX) / plot.width))
        onSeek?(min(max(time, 0), file.details.duration))
        needsDisplay = true
    }
}
