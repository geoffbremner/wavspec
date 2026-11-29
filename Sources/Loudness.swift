import Foundation

/// Whole-file loudness: integrated loudness to ITU-R BS.1770-4 (the same as -2 and -3 for mono and
/// stereo) and loudness range to EBU Tech 3342.
struct Loudness {
    /// LUFS. nil when the file is shorter than one 400 ms block; −∞ when every block is gated out.
    let integrated: Double?
    /// LU. nil when the file is shorter than one 3 s block.
    let range: Double?
}

/// Per channel, how much it counts (BS.1770-4). The channel order is assumed, not read from the file.
func loudnessWeights(channelCount: Int) -> [Double] {
    switch channelCount {
    case 5: return [1, 1, 1, 1.41, 1.41]       // L R C Ls Rs
    case 6: return [1, 1, 1, 0, 1.41, 1.41]    // L R C LFE Ls Rs
    default: return [Double](repeating: 1, count: channelCount)
    }
}

/// One second-order filter section, with a0 already divided out.
private struct Biquad {
    let b0: Double
    let b1: Double
    let b2: Double
    let a1: Double
    let a2: Double

    /// The two K-weighting stages, high shelf then high-pass, for any sample rate (libebur128's
    /// derivation). At 48 kHz this is the BS.1770 table.
    static func kWeighting(sampleRate: Double) -> (shelf: Biquad, highPass: Biquad) {
        var f0 = 1681.974450955533
        let gain = 3.999843853973347
        var q = 0.7071752369554196
        var k = tan(Double.pi * f0 / sampleRate)
        let vh = pow(10, gain / 20)
        let vb = pow(vh, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        let shelf = Biquad(b0: (vh + vb * k / q + k * k) / a0,
                           b1: 2 * (k * k - vh) / a0,
                           b2: (vh - vb * k / q + k * k) / a0,
                           a1: 2 * (k * k - 1) / a0,
                           a2: (1 - k / q + k * k) / a0)

        f0 = 38.13547087602444
        q = 0.5003270373238773
        k = tan(Double.pi * f0 / sampleRate)
        let d = 1 + k / q + k * k
        let highPass = Biquad(b0: 1, b1: -2, b2: 1,
                              a1: 2 * (k * k - 1) / d,
                              a2: (1 - k / q + k * k) / d)
        return (shelf, highPass)
    }
}

/// One channel's memory in both stages, carried across chunks.
private struct FilterState {
    var shelf1 = 0.0
    var shelf2 = 0.0
    var high1 = 0.0
    var high2 = 0.0

    /// Very small values become 0, so that silence never reaches the slow denormals.
    mutating func flush() {
        if abs(shelf1) < 1e-25 { shelf1 = 0 }
        if abs(shelf2) < 1e-25 { shelf2 = 0 }
        if abs(high1) < 1e-25 { high1 = 0 }
        if abs(high2) < 1e-25 { high2 = 0 }
    }
}

/// K-weights the samples (direct form II transposed) and returns the sum of the squared output.
private func filteredEnergy(_ samples: UnsafePointer<Float>, count: Int, shelf: Biquad, highPass: Biquad,
                            state: inout FilterState) -> Double {
    // Locals, so that the loop works in registers.
    var s1 = state.shelf1
    var s2 = state.shelf2
    var h1 = state.high1
    var h2 = state.high2
    var energy = 0.0
    for i in 0..<count {
        let x = Double(samples[i])
        let y = shelf.b0 * x + s1
        s1 = shelf.b1 * x - shelf.a1 * y + s2
        s2 = shelf.b2 * x - shelf.a2 * y
        let z = highPass.b0 * y + h1
        h1 = highPass.b1 * y - highPass.a1 * z + h2
        h2 = highPass.b2 * y - highPass.a2 * z
        energy += z * z
    }
    state.shelf1 = s1
    state.shelf2 = s2
    state.high1 = h1
    state.high2 = h2
    return energy
}

/// Feeds on every channel of every chunk; keeps one weighted K-weighted energy per complete 100 ms.
final class LoudnessBuilder {
    private let sampleRate: Double
    private let frameCount: Int
    private let weights: [Double]
    private let shelf: Biquad
    private let highPass: Biquad
    private var states: [FilterState]
    /// Per complete segment, its weighted energy and its length in frames.
    private var energies: [Double] = []
    private var lengths: [Int] = []
    private var position = 0
    private var segmentStart = 0
    private var segmentEnergy = 0.0

    init(sampleRate: Double, frameCount: Int, weights: [Double]) {
        self.sampleRate = sampleRate
        self.frameCount = frameCount
        self.weights = weights
        let stages = Biquad.kWeighting(sampleRate: sampleRate)
        shelf = stages.shelf
        highPass = stages.highPass
        states = [FilterState](repeating: FilterState(), count: weights.count)
    }

    private func boundary(_ k: Int) -> Int {
        return Int((Double(k) * sampleRate / 10).rounded(.down))
    }

    /// `data` holds `count` samples of each channel, following on from the last call.
    func append(_ data: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int) {
        var done = 0
        while done < count {
            let segmentEnd = boundary(energies.count + 1)
            // The frames after the last complete segment count for nothing.
            if segmentEnd > frameCount { break }
            let length = min(count - done, segmentEnd - position)
            if length > 0 {
                for (channel, weight) in weights.enumerated() where weight > 0 {
                    segmentEnergy += weight * filteredEnergy(data[channel] + done, count: length, shelf: shelf,
                                                             highPass: highPass, state: &states[channel])
                }
                done += length
                position += length
            }
            if position >= segmentEnd {
                energies.append(segmentEnergy)
                lengths.append(segmentEnd - segmentStart)
                segmentStart = segmentEnd
                segmentEnergy = 0
            }
        }
        for i in states.indices {
            states[i].flush()
        }
    }

    /// Uses the segments completed so far, which is all of them unless the read ended early.
    func finish() -> Loudness {
        return Loudness(integrated: integratedLoudness(), range: loudnessRange())
    }

    /// The mean power of every run of `size` segments, one starting at each segment.
    private func blockPowers(size: Int) -> [Double] {
        guard energies.count >= size else { return [] }
        return (0...(energies.count - size)).map { (first: Int) -> Double in
            let energy = energies[first..<first + size].reduce(0, +)
            let frames = lengths[first..<first + size].reduce(0, +)
            return energy / Double(frames)
        }
    }

    /// 400 ms blocks, gated at −70 LUFS and then at 10 LU below the mean of what is left.
    private func integratedLoudness() -> Double? {
        let blocks = blockPowers(size: 4)
        if blocks.isEmpty { return nil }
        let audible = blocks.filter { blockLoudness($0) > -70 }
        if audible.isEmpty { return -Double.infinity }
        let threshold = blockLoudness(mean(audible)) - 10
        return blockLoudness(mean(audible.filter { blockLoudness($0) > threshold }))
    }

    /// 3 s blocks, gated at −70 LUFS and 20 LU below the mean; the 10th to the 95th percentile.
    private func loudnessRange() -> Double? {
        let blocks = blockPowers(size: 30)
        if blocks.isEmpty { return nil }
        let audible = blocks.filter { blockLoudness($0) > -70 }
        if audible.isEmpty { return 0 }
        let threshold = blockLoudness(mean(audible)) - 20
        let values = audible.map { blockLoudness($0) }.filter { $0 > threshold }.sorted()
        if values.isEmpty { return 0 }
        let top = Double(values.count - 1)
        let low = values[Int(top * 0.10 + 0.5)]
        let high = values[Int(top * 0.95 + 0.5)]
        return high - low
    }
}

/// A K-weighted power in LUFS; −∞ for none.
private func blockLoudness(_ power: Double) -> Double {
    return power > 0 ? -0.691 + 10 * log10(power) : -Double.infinity
}

private func mean(_ values: [Double]) -> Double {
    return values.reduce(0, +) / Double(values.count)
}

/// "−23.0", "−∞", or "—" when there is no value.
func integratedText(_ lufs: Double?) -> String {
    guard let value = lufs else { return "\u{2014}" }
    return readoutText(value)
}

/// "10.0", or "—" when there is no value.
func rangeText(_ lu: Double?) -> String {
    guard let value = lu else { return "\u{2014}" }
    return String(format: "%.1f", value)
}
