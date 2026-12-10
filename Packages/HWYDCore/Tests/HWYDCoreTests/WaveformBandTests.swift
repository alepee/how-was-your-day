import XCTest
@testable import HWYDCore

final class WaveformBandTests: XCTestCase {
    func testShortSpanKeepsMinimumVisualWidthAndExpandedHitTarget() {
        // A 6 s passage on a 60 min recording over a 600 pt waveform is 1 pt wide in raw time.
        let bands = WaveformBand.layout(
            spans: [VoiceSpan(start: 1800, end: 1806)],
            duration: 3600,
            width: 600,
            minVisualWidth: 8,
            hitPadding: 10
        )
        XCTAssertEqual(bands.count, 1)
        let band = bands[0]
        XCTAssertEqual(band.visualWidth, 8, accuracy: 0.001)
        XCTAssertEqual(band.centerX, 300.5, accuracy: 0.001)
        XCTAssertEqual(band.hitMinX, band.visualMinX - 10, accuracy: 0.001)
        XCTAssertEqual(band.hitMaxX, band.visualMaxX + 10, accuracy: 0.001)

        // Clicking beside the narrow band still hits it; clicking far away returns nil.
        XCTAssertEqual(WaveformBand.hitTest(x: band.visualMinX - 8, in: bands), 0)
        XCTAssertEqual(WaveformBand.hitTest(x: band.visualMaxX + 8, in: bands), 0)
        XCTAssertNil(WaveformBand.hitTest(x: band.visualMinX - 15, in: bands))
        XCTAssertNil(WaveformBand.hitTest(x: band.visualMaxX + 15, in: bands))
    }

    func testEdgeSpansClampVisualAndHitBoundsWithinTrackWidth() {
        let bands = WaveformBand.layout(
            spans: [VoiceSpan(start: 0, end: 2), VoiceSpan(start: 3598, end: 3600)],
            duration: 3600,
            width: 600,
            minVisualWidth: 7,
            hitPadding: 10
        )
        XCTAssertEqual(bands.count, 2)
        XCTAssertEqual(bands[0].visualMinX, 0, accuracy: 0.001)
        XCTAssertEqual(bands[0].visualMaxX, 7, accuracy: 0.001)
        XCTAssertEqual(bands[0].hitMinX, 0, accuracy: 0.001)
        XCTAssertEqual(bands[1].visualMinX, 593, accuracy: 0.001)
        XCTAssertEqual(bands[1].visualMaxX, 600, accuracy: 0.001)
        XCTAssertEqual(bands[1].hitMaxX, 600, accuracy: 0.001)
    }

    func testAdjacentBandsPartitionHitTargetsAtMidpoint() {
        // Two passages whose visual centers are 14 pt apart (padding 10 would overlap).
        let bands = WaveformBand.layout(
            spans: [VoiceSpan(start: 600, end: 606), VoiceSpan(start: 684, end: 690)],
            duration: 3600,
            width: 600,
            minVisualWidth: 7,
            hitPadding: 10
        )
        XCTAssertEqual(bands.count, 2)
        XCTAssertEqual(bands[0].hitMaxX, bands[1].hitMinX, accuracy: 0.001)
        let boundary = bands[0].hitMaxX
        XCTAssertEqual(WaveformBand.hitTest(x: boundary - 0.5, in: bands), 0)
        XCTAssertEqual(WaveformBand.hitTest(x: boundary + 0.5, in: bands), 1)
    }

    func testWideSpanKeepsExactProportionalWidth() {
        let bands = WaveformBand.layout(
            spans: [VoiceSpan(start: 30, end: 60)],
            duration: 120,
            width: 400,
            minVisualWidth: 7,
            hitPadding: 10
        )
        XCTAssertEqual(bands.count, 1)
        XCTAssertEqual(bands[0].visualMinX, 100, accuracy: 0.001)
        XCTAssertEqual(bands[0].visualMaxX, 200, accuracy: 0.001)
    }

    func testInvalidInputsProduceEmptyLayout() {
        XCTAssertTrue(WaveformBand.layout(spans: [], duration: 100, width: 400).isEmpty)
        XCTAssertTrue(WaveformBand.layout(spans: [VoiceSpan(start: 0, end: 10)], duration: 0, width: 400).isEmpty)
        XCTAssertTrue(WaveformBand.layout(spans: [VoiceSpan(start: 0, end: 10)], duration: 100, width: 0).isEmpty)
    }
}
