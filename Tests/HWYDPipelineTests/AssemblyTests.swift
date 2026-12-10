import XCTest
import AVFoundation
import HWYDCore
@testable import HWYDPipeline

final class AssemblyTests: XCTestCase {
    func testAssemblyPreservesGapAndRejectsOverlap() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let audio = DataDirectoryAudio(directory: root)
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
        buffer.frameLength = 1600
        buffer.floatChannelData![0].update(repeating: 0.25, count: 1600)
        do { let file = try AVAudioFile(forWriting: root.appendingPathComponent("source.caf"), settings: format.settings); try file.write(from: buffer) }
        let chunks = [AudioChunk(source: .mic, relativePath: "source.caf", start: 0, duration: 0.1), AudioChunk(source: .mic, relativePath: "source.caf", start: 0.2, duration: 0.1)]
        let output = root.appendingPathComponent("full.caf")
        try DiarizationStage.assemble(chunks, audio: audio, destination: output)
        let file = try AVAudioFile(forReading: output)
        XCTAssertEqual(file.length, 4800)
        file.framePosition = 1600; try file.read(into: buffer, frameCount: 1600)
        XCTAssertTrue((0..<1600).allSatisfy { buffer.floatChannelData![0][$0] == 0 })
        var overlapping = chunks; overlapping[1].start = 0.05
        XCTAssertThrowsError(try DiarizationStage.assemble(overlapping, audio: audio, destination: root.appendingPathComponent("invalid.caf")))
    }

    func testAssemblyReads16BitFLACChunks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let audio = DataDirectoryAudio(directory: root)
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let pcm = root.appendingPathComponent("source.partial.caf")
        let flac = root.appendingPathComponent("source.caf")
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000)!
        buffer.frameLength = 8000
        buffer.floatChannelData![0].update(repeating: 0.25, count: 8000)
        do {
            let file = try AVAudioFile(forWriting: pcm, settings: AudioEncoding.partialSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        try AudioEncoding.encodeFLAC(from: pcm, to: flac)
        XCTAssertEqual(try AudioEncoding.formatID(of: flac), kAudioFormatFLAC)
        let chunks = [AudioChunk(source: .mic, relativePath: "source.caf", start: 0, duration: 0.5)]
        let output = root.appendingPathComponent("full.caf")
        try DiarizationStage.assemble(chunks, audio: audio, destination: output)
        let assembled = try AVAudioFile(forReading: output)
        XCTAssertEqual(assembled.length, 8000)
        let read = AVAudioPCMBuffer(pcmFormat: assembled.processingFormat, frameCapacity: 100)!
        try assembled.read(into: read, frameCount: 100)
        XCTAssertEqual(read.floatChannelData![0][50], 0.25, accuracy: 0.0001)
    }
}
