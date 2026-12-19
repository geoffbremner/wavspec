import Accelerate
import Foundation

struct MeterTable {
    let rms: [Float]
    let peak: [Float]
}

final class MeterBuilder {
    private static let windowBlocks = 18

    private let sampleRate: Double
    private let frameCount: Int
    private let blockCount: Int
    private let windowSamples: Double
    private var rms: [Float]
    private var peak: [Float]
    private var window = [Double](repeating: 0, count: MeterBuilder.windowBlocks)
    private var block = 1
    private var position = 0
    private var blockSquares = 0.0
    private var blockPeak: Float = 0
    private var blockHasSamples = false

    init(sampleRate: Double, frameCount: Int) {
        self.sampleRate = sampleRate
        self.frameCount = frameCount
        blockCount = Int((Double(frameCount) * 60 / sampleRate).rounded(.up))
        windowSamples = max(1, (0.3 * sampleRate).rounded())
        rms = [Float](repeating: 0, count: blockCount + 1)
        peak = [Float](repeating: 0, count: blockCount + 1)
    }

    private func boundary(_ k: Int) -> Int {
        return min(frameCount, Int((Double(k) * sampleRate / 60).rounded(.down)))
    }

    func append(_ samples: UnsafePointer<Float>, count: Int) {
        var done = 0
        while done < count && block <= blockCount {
            let length = min(count - done, boundary(block) - position)
            if length > 0 {
                var squares: Float = 0
                var largest: Float = 0
                vDSP_svesq(samples + done, 1, &squares, vDSP_Length(length))
                vDSP_maxmgv(samples + done, 1, &largest, vDSP_Length(length))
                blockSquares += Double(squares)
                blockPeak = max(blockPeak, largest)
                blockHasSamples = true
                done += length
                position += length
            }
            if position >= boundary(block) {
                completeBlock()
            }
        }
    }

    private func completeBlock() {
        window[block % MeterBuilder.windowBlocks] = blockSquares
        peak[block] = blockPeak
        rms[block] = Float((window.reduce(0, +) / windowSamples).squareRoot())
        block += 1
        blockSquares = 0
        blockPeak = 0
        blockHasSamples = false
    }

    func finish() -> MeterTable {
        if blockHasSamples && block <= blockCount {
            completeBlock()
        }
        window = []
        return MeterTable(rms: rms, peak: peak)
    }
}

func reading(table: MeterTable, time: Double) -> (rms: Float, peak: Float) {
    let index = min(max(Int((time * 60).rounded()), 0), table.rms.count - 1)
    let first = Int(time.rounded(.down)) * 60 + 1
    var held = table.peak[index]
    if first <= index {
        held = table.peak[max(0, first)...index].max() ?? held
    }
    return (table.rms[index], held)
}

func readoutReading(table: MeterTable, time: Double) -> (rms: Float, peak: Float) {
    guard time >= 1 else { return reading(table: table, time: time) }
    let last = table.rms.count - 1
    let second = Int(time.rounded(.down))
    let end = min(max(second * 60, 0), last)
    let start = min(max((second - 1) * 60 + 1, 0), end)
    let peak = table.peak[start...end].max() ?? table.peak[end]
    return (table.rms[end], peak)
}

let clipLevel = Float(pow(10.0, -0.05 / 20))
let clipHoldSeconds = 3.0
let clipFadeSeconds = 0.5

func clipStrength(table: MeterTable, time: Double) -> Double {
    let index = min(max(Int((time * 60).rounded()), 0), table.peak.count - 1)
    let first = max(0, index - Int(clipHoldSeconds * 60))
    guard let last = stride(from: index, through: first, by: -1).first(where: { table.peak[$0] >= clipLevel })
    else { return 0 }
    let age = Double(index - last) / 60
    let fadeStart = clipHoldSeconds - clipFadeSeconds
    if age <= fadeStart { return 1 }
    return min(max((clipHoldSeconds - age) / clipFadeSeconds, 0), 1)
}

func dbfs(_ amplitude: Float) -> Double {
    return amplitude > 0 ? 20 * log10(Double(amplitude)) : -Double.infinity
}

func readoutText(_ dB: Double) -> String {
    if !dB.isFinite || dB < -99.95 { return "\u{2212}\u{221E}" }
    let value = (dB * 10).rounded() / 10
    if value == 0 { return "0.0" }
    if value > 0 { return "+" + String(format: "%.1f", value) }
    return "\u{2212}" + String(format: "%.1f", -value)
}

func meterHeight(_ dB: Double) -> Double {
    return min(max((dB + 60) / 60, 0), 1)
}
