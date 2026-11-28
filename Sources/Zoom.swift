import Foundation

/// The part of the file the plots show. Time only.
struct TimeWindow {
    let duration: Double
    let maxZoom: Double
    private(set) var zoom: Double = 1
    private(set) var start: Double = 0

    var span: Double {
        return duration / zoom
    }

    /// At the largest zoom at least 1,024 frames are still visible.
    init(duration: Double, frameCount: Int) {
        self.duration = duration
        maxZoom = max(1, min(32, Double(frameCount) / 1024))
    }

    /// Where `time` falls across the window: 0 is the left edge, 1 the right.
    func fraction(of time: Double) -> Double {
        return (time - start) / span
    }

    func time(atFraction f: Double) -> Double {
        return start + span * f
    }

    func contains(_ time: Double) -> Bool {
        return time >= start && time <= start + span
    }

    /// Zooms so that `anchorTime` lands at `anchorFraction`, as far as the file's ends allow.
    mutating func setZoom(_ z: Double, anchorTime: Double, anchorFraction: Double) {
        zoom = min(max(z, 1), maxZoom)
        if zoom < 1.0001 { zoom = 1 }
        start = anchorTime - anchorFraction * span
        clampStart()
    }

    mutating func pan(bySeconds s: Double) {
        start += s
        clampStart()
    }

    mutating func centre(on time: Double) {
        start = time - span / 2
        clampStart()
    }

    /// Scrolling playback: the playhead moves to the middle, then the audio scrolls under it.
    /// The caller checks that the file is playing, zoomed, followed and not being dragged.
    mutating func follow(playTime: Double) {
        if contains(playTime) {
            start = max(start, playTime - span / 2)
            clampStart()
        } else {
            centre(on: playTime)
        }
    }

    private mutating func clampStart() {
        start = min(max(start, 0), max(0, duration - span))
    }
}

/// `base`, then each further level pooling pairs of columns by their maximum,
/// until a level has 64 columns or fewer.
func pooledPyramid(_ base: SpectrogramPicture) -> [SpectrogramPicture] {
    var levels = [base]
    var source = base
    while source.columns > 64 {
        let columns = (source.columns + 1) / 2
        let pooled = SpectrogramPicture(columns: columns, lowestHz: source.lowestHz,
                                        highestHz: source.highestHz)
        let pairs = source.columns / 2
        let sourceColumns = source.columns
        source.levels.withUnsafeBufferPointer { (from: UnsafeBufferPointer<UInt8>) -> Void in
            pooled.levels.withUnsafeMutableBufferPointer { (to: inout UnsafeMutableBufferPointer<UInt8>) -> Void in
                for row in 0..<SpectrogramPicture.rows {
                    let input = from.baseAddress! + row * sourceColumns
                    let output = to.baseAddress! + row * columns
                    for j in 0..<pairs {
                        output[j] = max(input[2 * j], input[2 * j + 1])
                    }
                    if pairs < columns {
                        output[pairs] = input[2 * pairs]
                    }
                }
            }
        }
        levels.append(pooled)
        source = pooled
    }
    return levels
}
