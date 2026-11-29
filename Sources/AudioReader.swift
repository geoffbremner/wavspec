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

/// What the panel knows as soon as the file is open: enough for the header, footer, layout and seeking.
struct OpenedFile {
    let url: URL
    let details: AudioDetails
    /// One per lane: "L"/"R" for two channels, else a single nil.
    let laneNames: [String?]
}

/// What one lane shows at first.
final class Lane {
    let name: String?
    let lows: [Float]
    let highs: [Float]
    /// The overview pictures, drawn at 1×.
    let pictures: [FrequencyScale: SpectrogramPicture]
    let meter: MeterTable

    init(name: String?, lows: [Float], highs: [Float],
         pictures: [FrequencyScale: SpectrogramPicture], meter: MeterTable) {
        self.name = name
        self.lows = lows
        self.highs = highs
        self.pictures = pictures
        self.meter = meter
    }
}

/// The result of the display read: everything needed to draw the plots and meters.
final class AudioData {
    let file: OpenedFile
    let lanes: [Lane]

    var url: URL {
        return file.url
    }

    var details: AudioDetails {
        return file.details
    }

    init(file: OpenedFile, lanes: [Lane]) {
        self.file = file
        self.lanes = lanes
    }
}

/// What is filled in after the panel is already showing the file.
final class DeferredData {
    /// Per lane index, per scale, the pyramid zoomed views draw from. Index 0 is the detail picture.
    let zoomPictures: [[FrequencyScale: [SpectrogramPicture]]]
    /// The whole file's.
    let loudness: Loudness

    init(zoomPictures: [[FrequencyScale: [SpectrogramPicture]]], loudness: Loudness) {
        self.zoomPictures = zoomPictures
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

/// Thrown by a read that was told to stop. Nothing is shown for it.
struct ReadCancelled: Error {}

/// Shared between the main thread and a background read. Cancelling makes the read stop at the next chunk.
final class ReadTicket {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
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

/// One lane's channels averaged to one, a chunk at a time.
private final class LaneMixer {
    private let channelIndices: [Int]
    private var mono: [Float]

    init(channelIndices: [Int], chunk: Int) {
        self.channelIndices = channelIndices
        mono = [Float](repeating: 0, count: chunk)
    }

    func channels(of data: UnsafePointer<UnsafeMutablePointer<Float>>) -> [UnsafePointer<Float>] {
        return channelIndices.map { UnsafePointer(data[$0]) }
    }

    /// Calls `body` with the `count` mixed samples.
    func mix(_ channels: [UnsafePointer<Float>], count: Int, _ body: (UnsafePointer<Float>) -> Void) {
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
            body(buffer.baseAddress!)
        }
    }
}

/// What the display read builds for one lane while the file streams past.
private final class DisplayLaneBuilder {
    private let name: String?
    private let mixer: LaneMixer
    private var waveform: WaveformBuilder
    private let overview: SpectrogramBuilder
    private let meter: MeterBuilder

    init(name: String?, channelIndices: [Int], frameCount: Int, sampleRate: Double, chunk: Int) {
        self.name = name
        mixer = LaneMixer(channelIndices: channelIndices, chunk: chunk)
        waveform = WaveformBuilder(frameCount: frameCount)
        overview = SpectrogramBuilder(frameCount: frameCount, sampleRate: sampleRate,
                                      columns: SpectrogramBuilder.overviewColumns(frameCount: frameCount))
        meter = MeterBuilder(sampleRate: sampleRate, frameCount: frameCount)
    }

    func append(data: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, position: Int) {
        let channels = mixer.channels(of: data)
        waveform.append(channels: channels, count: count, position: position)
        mixer.mix(channels, count: count) { (mono: UnsafePointer<Float>) -> Void in
            overview.append(mono, count: count)
            meter.append(mono, count: count)
        }
    }

    func finish() -> Lane {
        let wave = waveform.finish()
        return Lane(name: name, lows: wave.lows, highs: wave.highs, pictures: overview.finish(),
                    meter: meter.finish())
    }
}

/// What the deferred read builds for one lane: the pictures zoomed views are made from.
private final class DetailLaneBuilder {
    private let mixer: LaneMixer
    private let overviewPictures: [FrequencyScale: SpectrogramPicture]
    /// Missing when it would be the same picture as the overview.
    private let detail: SpectrogramBuilder?

    init(lane: Lane, channelIndices: [Int], frameCount: Int, sampleRate: Double, chunk: Int) {
        mixer = LaneMixer(channelIndices: channelIndices, chunk: chunk)
        overviewPictures = lane.pictures
        let detailColumns = SpectrogramBuilder.detailColumns(frameCount: frameCount)
        detail = detailColumns == SpectrogramBuilder.overviewColumns(frameCount: frameCount)
            ? nil
            : SpectrogramBuilder(frameCount: frameCount, sampleRate: sampleRate, columns: detailColumns)
    }

    func append(data: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int) {
        guard let detail = detail else { return }
        mixer.mix(mixer.channels(of: data), count: count) { (mono: UnsafePointer<Float>) -> Void in
            detail.append(mono, count: count)
        }
    }

    func finish() -> [FrequencyScale: [SpectrogramPicture]] {
        let detailPictures = detail?.finish() ?? overviewPictures
        return detailPictures.mapValues { (picture: SpectrogramPicture) -> [SpectrogramPicture] in
            return pooledPyramid(picture)
        }
    }
}

/// A file is read in up to three steps: `open`, then `readDisplay`, then `readDeferred`.
enum AudioReader {
    private static let chunkFrames = 65536

    /// Two channels are shown apart. Anything else is one lane of all the channels.
    private static func laneLayout(channelCount: Int) -> [(name: String?, channels: [Int])] {
        return channelCount == 2
            ? [(name: "L", channels: [0]), (name: "R", channels: [1])]
            : [(name: nil, channels: Array(0..<channelCount))]
    }

    /// Opens the file for its details. No audio is decoded.
    static func open(_ url: URL) throws -> OpenedFile {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frameCount = Int(file.length)
        let sampleRate = format.sampleRate
        let channelCount = Int(format.channelCount)
        if frameCount <= 0 || sampleRate <= 0 || channelCount <= 0 {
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
        let names = laneLayout(channelCount: channelCount).map { $0.name }
        return OpenedFile(url: url, details: details, laneNames: names)
    }

    /// Reads the file once for the waveform, the overview spectrograms and the meters.
    static func readDisplay(_ file: OpenedFile, ticket: ReadTicket?) throws -> AudioData {
        let details = file.details
        let builders = laneLayout(channelCount: details.channelCount).map { entry -> DisplayLaneBuilder in
            return DisplayLaneBuilder(name: entry.name, channelIndices: entry.channels,
                                      frameCount: details.frameCount, sampleRate: details.sampleRate,
                                      chunk: chunkFrames)
        }
        try stream(file, ticket: ticket) { data, count, position in
            for builder in builders {
                builder.append(data: data, count: count, position: position)
            }
        }
        return AudioData(file: file, lanes: builders.map { $0.finish() })
    }

    /// Reads the file again for what can wait: the zoom detail and the loudness.
    static func readDeferred(_ data: AudioData, ticket: ReadTicket?) throws -> DeferredData {
        let details = data.details
        let layout = laneLayout(channelCount: details.channelCount)
        let builders = zip(data.lanes, layout).map { pair -> DetailLaneBuilder in
            return DetailLaneBuilder(lane: pair.0, channelIndices: pair.1.channels,
                                     frameCount: details.frameCount, sampleRate: details.sampleRate,
                                     chunk: chunkFrames)
        }
        // Measured on the file's own channels: a lane's average would give the wrong loudness.
        let loudness = LoudnessBuilder(sampleRate: details.sampleRate, frameCount: details.frameCount,
                                       weights: loudnessWeights(channelCount: details.channelCount))
        try stream(data.file, ticket: ticket) { samples, count, _ in
            for builder in builders {
                builder.append(data: samples, count: count)
            }
            loudness.append(samples, count: count)
        }
        return DeferredData(zoomPictures: builders.map { $0.finish() }, loudness: loudness.finish())
    }

    /// Reads the file once, start to end, in chunks.
    private static func stream(_ opened: OpenedFile, ticket: ReadTicket?,
                               _ body: (UnsafePointer<UnsafeMutablePointer<Float>>, Int, Int) -> Void) throws {
        let file = try AVAudioFile(forReading: opened.url)
        let frameCount = opened.details.frameCount
        // The file may have been replaced since it was opened, and the builders are sized for what it was.
        let format = file.processingFormat
        if Int(format.channelCount) != opened.details.channelCount {
            throw ReadError(reason: "The file changed while it was being read.")
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(chunkFrames)) else {
            throw ReadError(reason: "There is not enough memory to read the file.")
        }
        var position = 0
        while position < frameCount {
            if ticket?.isCancelled ?? false { throw ReadCancelled() }
            do {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(chunkFrames))
            } catch {
                // Some compressed files report more frames than they hold.
                if position == 0 { throw error }
                break
            }
            let count = min(Int(buffer.frameLength), frameCount - position)
            guard count > 0, let data = buffer.floatChannelData else { break }
            body(data, count, position)
            position += count
        }
        if position == 0 {
            throw ReadError.noAudio
        }
    }
}
