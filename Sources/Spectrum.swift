import Accelerate
import Foundation

private let frameLength = 2048
private let binCount = 1024

private func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
    return min(max(value, low), high)
}

/// The transform behind one spectrogram column.
final class SpectrumAnalyzer {
    private let setup: FFTSetup
    private var window = [Float](repeating: 0, count: frameLength)
    private var windowed = [Float](repeating: 0, count: frameLength)
    private var real = [Float](repeating: 0, count: binCount)
    private var imaginary = [Float](repeating: 0, count: binCount)

    init() {
        setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))!
        vDSP_hann_window(&window, vDSP_Length(frameLength), Int32(vDSP_HANN_DENORM))
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
    }

    /// Squared magnitudes of 2,048 samples, 1,024 bins. Not rescaled: zrip's built-in
    /// factor of 2 with the 1024² divisor makes a full-scale sine read 0 dB.
    /// Bin 0 holds packed DC and Nyquist and is never read.
    func powers(frame: UnsafePointer<Float>, into out: inout [Float]) {
        vDSP_vmul(frame, 1, window, 1, &windowed, 1, vDSP_Length(frameLength))
        real.withUnsafeMutableBufferPointer { (r: inout UnsafeMutableBufferPointer<Float>) -> Void in
            imaginary.withUnsafeMutableBufferPointer { (i: inout UnsafeMutableBufferPointer<Float>) -> Void in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                windowed.withUnsafeBufferPointer { (w: UnsafeBufferPointer<Float>) -> Void in
                    w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: binCount) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(binCount))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, 11, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &out, 1, vDSP_Length(binCount))
            }
        }
    }
}

/// Which bins each of the 256 rows takes its level from.
struct RowTable {
    let first: [Int]
    let last: [Int]
    let centre: [Double]
    let lowest: Double
    let highest: Double

    static func make(scale: FrequencyScale, sampleRate: Double) -> RowTable {
        let highest = sampleRate / 2
        let lowest = scale == .logarithmic ? min(30, highest / 4) : 0
        let binWidth = sampleRate / Double(frameLength)
        var first: [Int] = []
        var last: [Int] = []
        var centre: [Double] = []
        for row in 0..<SpectrogramPicture.rows {
            switch scale {
            case .logarithmic:
                let t = 1 - Double(row) / 255
                let ratio = highest / lowest
                let start = lowest * pow(ratio, clamp(t - 1.0 / 510, 0, 1)) / binWidth
                let end = lowest * pow(ratio, clamp(t + 1.0 / 510, 0, 1)) / binWidth
                first.append(Int(clamp(start.rounded(.up), 1, 1023)))
                last.append(Int(clamp(end.rounded(.down), 1, 1023)))
                centre.append(clamp(lowest * pow(ratio, t) / binWidth, 1, 1023))
            case .linear:
                let start = Double((255 - row) * 4)
                let end = Double((256 - row) * 4)
                let low = Int(clamp(start.rounded(.up), 1, 1023))
                first.append(low)
                last.append(min(1023, max(low, Int(end.rounded(.up)) - 1)))
                centre.append(clamp((start + end) / 2, 1, 1023))
            }
        }
        return RowTable(first: first, last: last, centre: centre, lowest: lowest, highest: highest)
    }

    /// The stored level: 0 is -140 dB or less, 255 is 0 dB. `bytes` is `BinLevels` of `powers`.
    func level(row: Int, powers: [Float], bytes: [UInt8]) -> UInt8 {
        if last[row] > first[row] {
            // The level rises with the power, so the strongest bin has the highest byte.
            var strongest: UInt8 = 0
            for bin in first[row]...last[row] where bytes[bin] > strongest {
                strongest = bytes[bin]
            }
            return strongest
        }
        let bin = min(1022, Int(centre[row].rounded(.down)))
        let f = centre[row] - Double(bin)
        let power = Double(powers[bin]) * (1 - f) + Double(powers[bin + 1]) * f
        let dB = 10 * log10(power / (1024.0 * 1024.0) + 1e-15)
        return UInt8((clamp((dB + 140) / 140, 0, 1) * 255).rounded(.down))
    }
}

/// Every bin's stored level, worked out once per column with vForce, which is much quicker
/// than a logarithm for each row of each scale.
private struct BinLevels {
    private(set) var bytes = [UInt8](repeating: 0, count: binCount)
    private var scaled = [Float](repeating: 0, count: binCount)
    private var logs = [Float](repeating: 0, count: binCount)

    mutating func update(powers: [Float]) {
        let length = vDSP_Length(binCount)
        var count = Int32(binCount)
        var share: Float = 1 / (1024 * 1024)
        var tiny: Float = 1e-15
        vDSP_vsmsa(powers, 1, &share, &tiny, &scaled, 1, length)
        vvlog10f(&logs, scaled, &count)
        // (10 × log + 140) / 140 × 255, held to 0...255. The conversion rounds down.
        var slope: Float = 10 * 255 / 140
        var offset: Float = 255
        vDSP_vsmsa(logs, 1, &slope, &offset, &scaled, 1, length)
        var low: Float = 0
        var high: Float = 255
        vDSP_vclip(scaled, 1, &low, &high, &logs, 1, length)
        vDSP_vfixu8(logs, 1, &bytes, 1, length)
    }
}

/// Builds one lane's pictures in both scales as the samples arrive.
final class SpectrogramBuilder {
    private let columns: Int
    private let spacing: Double
    private let analyzer = SpectrumAnalyzer()
    private let tables: [FrequencyScale: RowTable]
    private let pictures: [FrequencyScale: SpectrogramPicture]
    private var powers = [Float](repeating: 0, count: binCount)
    private var binLevels = BinLevels()
    private var nextColumn = 0
    // Padded coordinates: padded index = file index + 1024.
    private var pending = [Float](repeating: 0, count: 1024)
    private var pendingStart = 0

    /// The picture stretched over the panel at 1×.
    static func overviewColumns(frameCount: Int) -> Int {
        return min(max(frameCount / 256, 64), 1200)
    }

    /// The finer picture that zoomed views are made from.
    static func detailColumns(frameCount: Int) -> Int {
        return min(max(frameCount / 256, 64), 19_200)
    }

    init(frameCount: Int, sampleRate: Double, columns columnCount: Int) {
        columns = columnCount
        spacing = Double(frameCount) / Double(columnCount)
        var tables: [FrequencyScale: RowTable] = [:]
        var pictures: [FrequencyScale: SpectrogramPicture] = [:]
        for scale in [FrequencyScale.logarithmic, FrequencyScale.linear] {
            let table = RowTable.make(scale: scale, sampleRate: sampleRate)
            tables[scale] = table
            pictures[scale] = SpectrogramPicture(columns: columnCount, lowestHz: table.lowest,
                                                 highestHz: table.highest)
        }
        self.tables = tables
        self.pictures = pictures
    }

    private func start(of column: Int) -> Int {
        return Int(((Double(column) + 0.5) * spacing).rounded(.down))
    }

    func append(_ samples: UnsafePointer<Float>, count: Int) {
        pending.append(contentsOf: UnsafeBufferPointer(start: samples, count: count))
        while nextColumn < columns && start(of: nextColumn) + frameLength <= pendingStart + pending.count {
            let offset = start(of: nextColumn) - pendingStart
            pending.withUnsafeBufferPointer { (buffer: UnsafeBufferPointer<Float>) -> Void in
                analyse(buffer.baseAddress! + offset)
            }
        }
        // Drop the samples no later column needs.
        let needed = nextColumn < columns ? start(of: nextColumn) : pendingStart + pending.count
        let drop = min(max(0, needed - pendingStart), pending.count)
        pending.removeFirst(drop)
        pendingStart += drop
    }

    /// Analyses the remaining columns, with silence for whatever is missing.
    func finish() -> [FrequencyScale: SpectrogramPicture] {
        while nextColumn < columns {
            var frame = [Float](repeating: 0, count: frameLength)
            let offset = start(of: nextColumn) - pendingStart
            let available = max(0, min(frameLength, pending.count - offset))
            for i in 0..<available {
                frame[i] = pending[offset + i]
            }
            frame.withUnsafeBufferPointer { (buffer: UnsafeBufferPointer<Float>) -> Void in
                analyse(buffer.baseAddress!)
            }
        }
        pending = []
        return pictures
    }

    private func analyse(_ frame: UnsafePointer<Float>) {
        analyzer.powers(frame: frame, into: &powers)
        binLevels.update(powers: powers)
        for (scale, picture) in pictures {
            let table = tables[scale]!
            for row in 0..<SpectrogramPicture.rows {
                picture.levels[row * columns + nextColumn] = table.level(row: row, powers: powers, bytes: binLevels.bytes)
            }
        }
        nextColumn += 1
    }
}

// MARK: - Frequency marks

struct FrequencyMark {
    let hz: Double
    let isTop: Bool
}

/// Top marks (24k, then 22k) followed by the other marks, highest first.
func marks(scale: FrequencyScale, lowest: Double, highest: Double) -> [FrequencyMark] {
    let tops: [Double] = [24000, 22000]
    var result = tops.filter { $0 <= highest }.map { FrequencyMark(hz: $0, isTop: true) }
    var others: [Double] = []
    switch scale {
    case .logarithmic:
        let fixed: [Double] = [20000, 10000, 1000, 100]
        others = fixed.filter { $0 >= lowest && $0 <= highest }
    case .linear:
        let step: Double
        if highest < 12000 {
            step = 2000
        } else if highest < 30000 {
            step = 5000
        } else if highest < 60000 {
            step = 10000
        } else {
            step = 20000
        }
        var f = step
        while f < highest {
            if !tops.contains(f) { others.append(f) }
            f += step
        }
        others.reverse()
    }
    result += others.map { FrequencyMark(hz: $0, isTop: false) }
    return result
}

/// 0 at the bottom of the picture, 1 at the top.
func height(of hz: Double, scale: FrequencyScale, lowest: Double, highest: Double) -> Double {
    switch scale {
    case .logarithmic: return log(hz / lowest) / log(highest / lowest)
    case .linear: return hz / highest
    }
}

func markLabel(_ hz: Double) -> String {
    return hz < 1000 ? "\(Int(hz))" : "\(Int(hz / 1000))k"
}
