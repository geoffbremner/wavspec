import AVFoundation
import Accelerate

// MARK: - Model

enum FrequencyScale: String {
    case logarithmic
    case linear

    var toggled: FrequencyScale {
        return self == .logarithmic ? .linear : .logarithmic
    }
}

/// `m:ss`, or `h:mm:ss` from one hour. Seconds are rounded down.
func formatLength(_ seconds: Double) -> String {
    let total = Int(max(0, seconds).rounded(.down))
    let hours = total / 3600
    let minutes = (total / 60) % 60
    let secs = total % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
    return String(format: "%d:%02d", minutes, secs)
}

struct AudioDetails {
    let frameCount: Int
    let sampleRate: Double
    let channelCount: Int
    let bitDepth: Int?
    let isFloat: Bool
    let kind: String?

    var duration: Double {
        return Double(frameCount) / sampleRate
    }

    var detailsLine: String {
        var parts = [formatLength(duration)]
        if let bits = bitDepth {
            parts.append("\(bits)-bit" + (isFloat ? " float" : ""))
        }
        let kHz = sampleRate / 1000
        let rate = kHz == kHz.rounded() ? String(format: "%.0f", kHz) : String(format: "%.1f", kHz)
        parts.append(rate + " kHz")
        switch channelCount {
        case 1: parts.append("mono")
        case 2: parts.append("stereo")
        default: parts.append("\(channelCount) channels")
        }
        if let kind = kind {
            parts.append(kind)
        }
        return parts.joined(separator: "  ·  ")
    }
}

/// One spectrogram: a level byte per column and row. Row 0 is the top.
final class SpectrogramPicture {
    static let rows = 256

    let columns: Int
    let lowestHz: Double
    let highestHz: Double
    var levels: [UInt8]    // row-major: levels[row * columns + column]

    init(columns: Int, lowestHz: Double, highestHz: Double) {
        self.columns = columns
        self.lowestHz = lowestHz
        self.highestHz = highestHz
        levels = [UInt8](repeating: 0, count: columns * SpectrogramPicture.rows)
    }
}

final class Lane {
    let name: String?
    let lows: [Float]
    let highs: [Float]
    let pictures: [FrequencyScale: SpectrogramPicture]
    /// Per scale, the pyramid zoomed views draw from. Index 0 is the detail picture.
    let zoomPictures: [FrequencyScale: [SpectrogramPicture]]
    let meter: MeterTable

    init(name: String?, lows: [Float], highs: [Float],
         pictures: [FrequencyScale: SpectrogramPicture],
         zoomPictures: [FrequencyScale: [SpectrogramPicture]], meter: MeterTable) {
        self.name = name
        self.lows = lows
        self.highs = highs
        self.pictures = pictures
        self.zoomPictures = zoomPictures
        self.meter = meter
    }
}

final class AudioData {
    let url: URL
    let details: AudioDetails
    let lanes: [Lane]
    let loudness: Loudness

    init(url: URL, details: AudioDetails, lanes: [Lane], loudness: Loudness) {
        self.url = url
        self.details = details
        self.lanes = lanes
        self.loudness = loudness
    }
}

struct ReadError: LocalizedError {
    let reason: String

    var errorDescription: String? {
        return reason
    }

    static let noAudio = ReadError(reason: "The file has no audio in it.")
}

// MARK: - Waveform

/// Lowest and highest sample per slice, about 128,000 slices.
private struct WaveformBuilder {
    private let framesPerSlice: Int
    private var lows: [Float]
    private var highs: [Float]

    init(frameCount: Int) {
        framesPerSlice = max(1, (frameCount + 127_999) / 128_000)
        let slices = (frameCount + framesPerSlice - 1) / framesPerSlice
        lows = [Float](repeating: Float.infinity, count: slices)
        highs = [Float](repeating: -Float.infinity, count: slices)
    }

    /// `channels` all hold `count` samples starting at file frame `position`.
    mutating func append(channels: [UnsafePointer<Float>], count: Int, position: Int) {
        var done = 0
        while done < count {
            let slice = (position + done) / framesPerSlice
            if slice >= lows.count { break }
            let length = min(count - done, (slice + 1) * framesPerSlice - (position + done))
            for channel in channels {
                var low: Float = 0
                var high: Float = 0
                vDSP_minv(channel + done, 1, &low, vDSP_Length(length))
                vDSP_maxv(channel + done, 1, &high, vDSP_Length(length))
                lows[slice] = min(lows[slice], low)
                highs[slice] = max(highs[slice], high)
            }
            done += length
        }
    }

    func finish() -> (lows: [Float], highs: [Float]) {
        var outLows = lows
        var outHighs = highs
        for i in 0..<outLows.count where outLows[i] > outHighs[i] {
            outLows[i] = 0
            outHighs[i] = 0
        }
        return (outLows, outHighs)
    }
}

// MARK: - Reading

/// Everything built for one lane while the file streams past.
private final class LaneBuilder {
    let name: String?
    let channelIndices: [Int]
    private var waveform: WaveformBuilder
    private let overview: SpectrogramBuilder
    /// Missing when it would be the same picture as the overview.
    private let detail: SpectrogramBuilder?
    private let meter: MeterBuilder
    private var mono: [Float]

    init(name: String?, channelIndices: [Int], frameCount: Int, sampleRate: Double, chunk: Int) {
        self.name = name
        self.channelIndices = channelIndices
        waveform = WaveformBuilder(frameCount: frameCount)
        let overviewColumns = SpectrogramBuilder.overviewColumns(frameCount: frameCount)
        let detailColumns = SpectrogramBuilder.detailColumns(frameCount: frameCount)
        overview = SpectrogramBuilder(frameCount: frameCount, sampleRate: sampleRate, columns: overviewColumns)
        detail = detailColumns == overviewColumns
            ? nil
            : SpectrogramBuilder(frameCount: frameCount, sampleRate: sampleRate, columns: detailColumns)
        meter = MeterBuilder(sampleRate: sampleRate, frameCount: frameCount)
        mono = [Float](repeating: 0, count: chunk)
    }

    func append(data: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, position: Int) {
        let channels: [UnsafePointer<Float>] = channelIndices.map { UnsafePointer(data[$0]) }
        waveform.append(channels: channels, count: count, position: position)

        // The lane's channels averaged to one.
        let length = vDSP_Length(count)
        mono.withUnsafeMutableBufferPointer { (buffer: inout UnsafeMutableBufferPointer<Float>) -> Void in
            let out = buffer.baseAddress!
            out.initialize(from: channels[0], count: count)
            if channels.count > 1 {
                for channel in channels.dropFirst() {
                    vDSP_vadd(out, 1, channel, 1, out, 1, length)
                }
                var share = 1 / Float(channels.count)
                vDSP_vsmul(out, 1, &share, out, 1, length)
            }
        }
        mono.withUnsafeBufferPointer { (buffer: UnsafeBufferPointer<Float>) -> Void in
            overview.append(buffer.baseAddress!, count: count)
            detail?.append(buffer.baseAddress!, count: count)
            meter.append(buffer.baseAddress!, count: count)
        }
    }

    func finish() -> Lane {
        let wave = waveform.finish()
        let overviewPictures = overview.finish()
        let detailPictures = detail?.finish() ?? overviewPictures
        let zoomPictures = detailPictures.mapValues { (picture: SpectrogramPicture) -> [SpectrogramPicture] in
            return pooledPyramid(picture)
        }
        return Lane(name: name, lows: wave.lows, highs: wave.highs, pictures: overviewPictures,
                    zoomPictures: zoomPictures, meter: meter.finish())
    }
}

enum AudioReader {
    private static let chunkFrames = 65536

    /// Reads the file once, start to end, in chunks.
    static func read(_ url: URL) throws -> AudioData {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frameCount = Int(file.length)
        let sampleRate = format.sampleRate
        let channelCount = Int(format.channelCount)
        if frameCount <= 0 || sampleRate <= 0 || channelCount <= 0 {
            throw ReadError.noAudio
        }

        let layout: [(String?, [Int])] = channelCount == 2
            ? [("L", [0]), ("R", [1])]
            : [(nil, Array(0..<channelCount))]
        let builders = layout.map { entry -> LaneBuilder in
            return LaneBuilder(name: entry.0, channelIndices: entry.1, frameCount: frameCount,
                               sampleRate: sampleRate, chunk: chunkFrames)
        }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(chunkFrames)) else {
            throw ReadError(reason: "There is not enough memory to read the file.")
        }
        // Measured on the file's own channels: a lane's average would give the wrong loudness.
        let loudness = LoudnessBuilder(sampleRate: sampleRate, frameCount: frameCount,
                                       weights: loudnessWeights(channelCount: channelCount))
        var position = 0
        while position < frameCount {
            do {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(chunkFrames))
            } catch {
                // Some compressed files report more frames than they hold.
                if position == 0 { throw error }
                break
            }
            let count = min(Int(buffer.frameLength), frameCount - position)
            guard count > 0, let data = buffer.floatChannelData else { break }
            for builder in builders {
                builder.append(data: data, count: count, position: position)
            }
            loudness.append(data, count: count)
            position += count
        }
        if position == 0 {
            throw ReadError.noAudio
        }

        let own = file.fileFormat.streamDescription.pointee
        let isPCM = own.mFormatID == kAudioFormatLinearPCM
        let details = AudioDetails(
            frameCount: frameCount,
            sampleRate: sampleRate,
            channelCount: channelCount,
            bitDepth: isPCM && own.mBitsPerChannel > 0 ? Int(own.mBitsPerChannel) : nil,
            isFloat: isPCM && (own.mFormatFlags & kAudioFormatFlagIsFloat) != 0,
            kind: url.pathExtension.isEmpty ? nil : url.pathExtension.uppercased())
        return AudioData(url: url, details: details, lanes: builders.map { $0.finish() },
                         loudness: loudness.finish())
    }
}
