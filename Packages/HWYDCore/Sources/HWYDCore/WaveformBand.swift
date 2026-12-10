import Foundation

/// Visual span and expanded clickable hit target for one highlighted passage on a waveform.
/// Short passages keep a minimum visual width and a generous hit target partitioned at midpoints
/// between adjacent bands so nearby passages stay independently clickable on long recordings.
public struct WaveformBand: Equatable, Sendable {
    public var index: Int
    public var from: Double
    public var to: Double
    public var visualMinX: Double
    public var visualMaxX: Double
    public var hitMinX: Double
    public var hitMaxX: Double

    public var visualWidth: Double { visualMaxX - visualMinX }
    public var centerX: Double { (visualMinX + visualMaxX) / 2 }

    public init(index: Int, from: Double, to: Double, visualMinX: Double, visualMaxX: Double, hitMinX: Double, hitMaxX: Double) {
        self.index = index
        self.from = from
        self.to = to
        self.visualMinX = visualMinX
        self.visualMaxX = visualMaxX
        self.hitMinX = hitMinX
        self.hitMaxX = hitMaxX
    }

    public static func layout(
        spans: [VoiceSpan],
        duration: Double,
        width: Double,
        minVisualWidth: Double = 5,
        hitPadding: Double = 10
    ) -> [WaveformBand] {
        guard duration.isFinite, duration > 0, width.isFinite, width > 0, !spans.isEmpty else { return [] }
        let minWidth = min(width, max(1, minVisualWidth))
        let pad = max(0, hitPadding)
        var bands: [WaveformBand] = []
        bands.reserveCapacity(spans.count)

        for (index, span) in spans.enumerated() {
            let start = max(0, min(duration, span.start))
            let end = max(start, min(duration, span.end))
            let rawMin = width * start / duration
            let rawMax = width * end / duration
            let visualMin: Double
            let visualMax: Double
            if rawMax - rawMin < minWidth {
                let center = (rawMin + rawMax) / 2
                visualMin = max(0, min(width - minWidth, center - minWidth / 2))
                visualMax = min(width, visualMin + minWidth)
            } else {
                visualMin = rawMin
                visualMax = rawMax
            }
            bands.append(WaveformBand(
                index: index,
                from: start,
                to: end,
                visualMinX: visualMin,
                visualMaxX: visualMax,
                hitMinX: max(0, visualMin - pad),
                hitMaxX: min(width, visualMax + pad)
            ))
        }

        // Partition overlapping hit targets at the midpoint between adjacent bands (1D Voronoi).
        if bands.count > 1 {
            for i in 0..<(bands.count - 1) {
                if bands[i].hitMaxX > bands[i + 1].hitMinX {
                    let midpoint: Double
                    if bands[i].visualMaxX <= bands[i + 1].visualMinX {
                        midpoint = (bands[i].visualMaxX + bands[i + 1].visualMinX) / 2
                    } else {
                        midpoint = (bands[i].centerX + bands[i + 1].centerX) / 2
                    }
                    bands[i].hitMaxX = midpoint
                    bands[i + 1].hitMinX = midpoint
                }
            }
        }
        return bands
    }

    /// Returns the index of the band whose expanded hit target contains `x`, preferring the closest center on a shared boundary.
    public static func hitTest(x: Double, in bands: [WaveformBand]) -> Int? {
        guard x.isFinite else { return nil }
        var match: WaveformBand?
        for band in bands where x >= band.hitMinX && x <= band.hitMaxX {
            if let existing = match {
                if abs(x - band.centerX) < abs(x - existing.centerX) { match = band }
            } else {
                match = band
            }
        }
        return match?.index
    }
}
