import AVFoundation
import Darwin
import XCTest
@testable import HWYDCore

final class AudioEncodingTests: XCTestCase, @unchecked Sendable {
    private func makeDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HWYD-encoding-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func writePCM(_ url: URL, frames: Int, settings: [String: Any]? = nil) throws -> [Float] {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: AudioEncoding.sampleRate, channels: AudioEncoding.channels))
        let file = try AVAudioFile(forWriting: url, settings: settings ?? format.settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        var samples = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            // Alternating speech-like tone and silence so compression gain is realistic.
            let active = (i / 4000) % 2 == 0
            let value: Float = active ? Float(sin(Double(i) * 2 * .pi * 440 / AudioEncoding.sampleRate)) * 0.4 : 0
            samples[i] = value
            buffer.floatChannelData![0][i] = value
        }
        try file.write(from: buffer)
        return samples
    }

    func testEncodesFloat32AndInt16PCMAs16BitFLACWithExactLengthAndSamples() throws {
        let dir = try makeDirectory()
        let floatURL = dir.appendingPathComponent("float.caf")
        let int16URL = dir.appendingPathComponent("int16.caf")
        let frames = 32_000 // 2 seconds
        let expected = try writePCM(floatURL, frames: frames)
        _ = try writePCM(int16URL, frames: frames, settings: AudioEncoding.partialSettings)

        XCTAssertTrue(try AudioEncoding.isCompactablePCM(floatURL))
        XCTAssertTrue(try AudioEncoding.isCompactablePCM(int16URL))

        let floatSize = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: floatURL.path)[.size] as? Int64)
        for (label, source) in [("float", floatURL), ("int16", int16URL)] {
            let dest = dir.appendingPathComponent("\(label)-sealed.caf")
            let written = try AudioEncoding.encodeFLAC(from: source, to: dest)
            XCTAssertEqual(written, AVAudioFramePosition(frames))
            XCTAssertEqual(try AudioEncoding.formatID(of: dest), kAudioFormatFLAC)
            XCTAssertFalse(try AudioEncoding.isCompactablePCM(dest))

            let attrs = try FileManager.default.attributesOfItem(atPath: dest.path)
            XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
            let flacSize = try XCTUnwrap(attrs[.size] as? Int64)
            // 16-bit FLAC on 50% silence + tone must be far smaller than Float32 PCM (and smaller than 16-bit PCM).
            XCTAssertLessThan(flacSize, floatSize / 4, "\(label): expected 16-bit FLAC to compress well, got \(flacSize) vs \(floatSize)")

            let reader = try AVAudioFile(forReading: dest, commonFormat: .pcmFormatFloat32, interleaved: false)
            XCTAssertEqual(reader.length, AVAudioFramePosition(frames))
            let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: AVAudioFrameCount(frames)))
            try reader.read(into: buf)
            XCTAssertEqual(Int(buf.frameLength), frames)
            let decoded = buf.floatChannelData![0]
            var maxError: Float = 0
            for i in 0..<frames { maxError = max(maxError, abs(decoded[i] - expected[i])) }
            XCTAssertLessThanOrEqual(maxError, 1.0 / 32768.0 + 1e-6)
        }
    }

    func testCompactIfPCMReplacesAtomicallyPreservesDateAndSkipsPartialsAndSymlinks() throws {
        let dir = try makeDirectory()
        let chunk = dir.appendingPathComponent("mic-000000.caf")
        let expected = try writePCM(chunk, frames: 32_000)
        let originalDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: chunk.path)
        let beforeSize = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: chunk.path)[.size] as? Int64)

        XCTAssertTrue(try AudioEncoding.compactIfPCM(at: chunk))
        XCTAssertEqual(try AudioEncoding.formatID(of: chunk), kAudioFormatFLAC)
        let afterAttrs = try FileManager.default.attributesOfItem(atPath: chunk.path)
        let afterSize = try XCTUnwrap(afterAttrs[.size] as? Int64)
        XCTAssertLessThan(afterSize, beforeSize / 4)
        XCTAssertEqual((afterAttrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0, originalDate.timeIntervalSince1970, accuracy: 1)

        // Second pass is a no-op.
        XCTAssertFalse(try AudioEncoding.compactIfPCM(at: chunk))

        // Read back and verify sample accuracy.
        let reader = try AVAudioFile(forReading: chunk, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: 32_000))
        try reader.read(into: buf)
        XCTAssertEqual(buf.floatChannelData![0][100], expected[100], accuracy: 1.0 / 32768.0 + 1e-6)

        // Never compact `.partial.caf` files.
        let partial = dir.appendingPathComponent("mic-000001.partial.caf")
        _ = try writePCM(partial, frames: 8000, settings: AudioEncoding.partialSettings)
        XCTAssertFalse(try AudioEncoding.compactIfPCM(at: partial))
        XCTAssertTrue(try AudioEncoding.isCompactablePCM(partial))

        // Tiny slices below one FLAC block stay 16-bit Linear PCM with exact length.
        let tiny = dir.appendingPathComponent("tiny.caf")
        _ = try writePCM(tiny, frames: 1600)
        XCTAssertFalse(try AudioEncoding.compactIfPCM(at: tiny))
        let tinySealed = dir.appendingPathComponent("tiny-sealed.caf")
        XCTAssertEqual(try AudioEncoding.encodeFLAC(from: tiny, to: tinySealed), 1600)
        XCTAssertEqual(try AudioEncoding.formatID(of: tinySealed), kAudioFormatLinearPCM)
        XCTAssertEqual(try AVAudioFile(forReading: tinySealed).length, 1600)

        // Never follow symbolic links.
        let target = dir.appendingPathComponent("outside.caf")
        _ = try writePCM(target, frames: 8000)
        let link = dir.appendingPathComponent("link.caf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertFalse(try AudioEncoding.compactIfPCM(at: link))
        XCTAssertTrue(try AudioEncoding.isCompactablePCM(target))
    }

    func testUnclosedPartialPCMInt16RecoversAndSealsAsFLAC() throws {
        let root = try makeDirectory()
        let id = UUID()
        let folder = root.appendingPathComponent(DataDirectoryAudio.relativeFolder(for: id))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(["start_frames": "0"]).write(to: folder.appendingPathComponent("000000.json"))

        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: AudioEncoding.sampleRate, channels: AudioEncoding.channels))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        buffer.frameLength = 16_000
        for i in 0..<16_000 { buffer.floatChannelData![0][i] = 0.25 }

        // Keep writers alive (unclosed) while copying their bytes to simulate a sudden crash mid-chunk.
        // Core Audio flushes in 4096-frame (8 KB) blocks, so 16 000 frames leaves >= 12 288 frames on disk.
        var openWriters: [AVAudioFile] = []
        for source in ["mic", "system"] {
            let live = folder.appendingPathComponent("live-\(source).caf")
            let writer = try AVAudioFile(forWriting: live, settings: AudioEncoding.partialSettings,
                                         commonFormat: .pcmFormatFloat32, interleaved: false)
            try writer.write(from: buffer)
            openWriters.append(writer)
            try FileManager.default.copyItem(at: live, to: folder.appendingPathComponent("\(source)-000000.partial.caf"))
        }
        withExtendedLifetime(openWriters) {}

        let recovered = try AudioRecovery.recover(in: root, recordingID: id)
        XCTAssertEqual(recovered.count, 2)
        XCTAssertEqual(recovered[0].duration, recovered[1].duration)
        XCTAssertGreaterThanOrEqual(recovered[0].duration, 0.5)
        for chunk in recovered {
            let url = root.appendingPathComponent(chunk.relativePath)
            XCTAssertEqual(try AudioEncoding.formatID(of: url), kAudioFormatFLAC)
        }
    }

    func testStoreCompactsOwnedPCMChunkAndRespectsLockAndRecordingState() async throws {
        let root = try makeDirectory()
        let store = try SessionStore(directory: root)
        var session = Recording(title: "Legacy PCM", duration: 2)
        let folder = try store.audio.sessionFolder(for: session.id)
        let chunk = AudioChunk(source: .mic, relativePath: folder.chunkPath("mic-000000.caf"), start: 0, duration: 2)
        let url = try store.audio.url(for: chunk)
        _ = try writePCM(url, frames: 32_000)
        session.audioChunks = [chunk]
        session = try await store.save(session)

        // While pipeline.lock is held, compaction yields immediately without touching the file.
        let lock = open(root.appendingPathComponent("pipeline.lock").path, O_CREAT | O_RDWR, 0o600)
        XCTAssertGreaterThanOrEqual(lock, 0)
        XCTAssertEqual(flock(lock, LOCK_EX | LOCK_NB), 0)
        let busy = await store.compactAudioChunk(chunk, of: session.id)
        XCTAssertEqual(busy, .busy)
        XCTAssertTrue(try AudioEncoding.isCompactablePCM(url))
        flock(lock, LOCK_UN)
        close(lock)

        // Once free, compaction encodes to 16-bit FLAC in place.
        let compacted = await store.compactAudioChunk(chunk, of: session.id)
        XCTAssertEqual(compacted, .compacted)
        XCTAssertEqual(try AudioEncoding.formatID(of: url), kAudioFormatFLAC)

        // Already-FLAC chunk skips without even needing pipeline.lock.
        let lock2 = open(root.appendingPathComponent("pipeline.lock").path, O_CREAT | O_RDWR, 0o600)
        defer { flock(lock2, LOCK_UN); close(lock2) }
        XCTAssertEqual(flock(lock2, LOCK_EX | LOCK_NB), 0)
        let skipped = await store.compactAudioChunk(chunk, of: session.id)
        XCTAssertEqual(skipped, .alreadyCompact)
        flock(lock2, LOCK_UN)

        // Recording session is never compacted.
        var active = Recording(title: "Active", duration: 2, state: .recording)
        let activeFolder = try store.audio.sessionFolder(for: active.id)
        let activeChunk = AudioChunk(source: .mic, relativePath: activeFolder.chunkPath("mic-000000.caf"), start: 0, duration: 2)
        let activeURL = try store.audio.url(for: activeChunk)
        _ = try writePCM(activeURL, frames: 32_000)
        active.audioChunks = [activeChunk]
        active = try await store.save(active)
        let skippedActive = await store.compactAudioChunk(activeChunk, of: active.id)
        XCTAssertEqual(skippedActive, .skipped)
        XCTAssertTrue(try AudioEncoding.isCompactablePCM(activeURL))
    }

    func testOrphanSweepCleansSettledCompactAndSealStagingFiles() throws {
        let root = try makeDirectory()
        let audio = DataDirectoryAudio(directory: root)
        let session = Recording(title: "Live")
        let folder = try audio.sessionFolder(for: session.id)
        let compact = folder.url.appendingPathComponent(".compact-\(UUID().uuidString).caf")
        let seal = folder.url.appendingPathComponent(".seal-\(UUID().uuidString).caf")
        try Data("leftover".utf8).write(to: compact)
        try Data("leftover".utf8).write(to: seal)

        // Fresh staging files are kept during the quiet period.
        let fresh = SessionFiles(audio: audio).removeOrphans(keeping: [session], now: .now)
        XCTAssertTrue(fresh.removed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: compact.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: seal.path))

        // Settled staging files are swept.
        let swept = SessionFiles(audio: audio).removeOrphans(keeping: [session], now: .now.addingTimeInterval(SessionFiles.orphanQuietPeriod + 60))
        XCTAssertEqual(swept.removed.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: compact.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: seal.path))
    }

    func testOrphanSweepRemovesAPartialChunkOnlyOnceItsSealedCopyReads() throws {
        let root = try makeDirectory()
        let audio = DataDirectoryAudio(directory: root)
        var session = Recording(title: "Live", duration: 2)
        let folder = try audio.sessionFolder(for: session.id)
        let sealed = AudioChunk(source: .mic, relativePath: folder.chunkPath("mic-000000.caf"), start: 0, duration: 2)
        let unreadable = AudioChunk(source: .system, relativePath: folder.chunkPath("system-000000.caf"), start: 0, duration: 2)
        _ = try writePCM(try audio.url(for: sealed), frames: 32_000)
        try Data("not audio".utf8).write(to: try audio.url(for: unreadable))
        let partial = folder.url.appendingPathComponent("mic-000000.partial.caf")
        let keptPartial = folder.url.appendingPathComponent("system-000000.partial.caf")
        let unsealedPartial = folder.url.appendingPathComponent("mic-000001.partial.caf")
        for url in [partial, keptPartial, unsealedPartial] { _ = try writePCM(url, frames: 32_000) }
        session.audioChunks = [sealed, unreadable]
        let later = Date.now.addingTimeInterval(SessionFiles.orphanQuietPeriod + 60)

        var recording = session
        recording.state = .recording
        _ = SessionFiles(audio: audio).removeOrphans(keeping: [recording], now: later)
        XCTAssertTrue(FileManager.default.fileExists(atPath: partial.path), "A capture still writing may need it")
        _ = SessionFiles(audio: audio).removeOrphans(keeping: [session], now: .now)
        XCTAssertTrue(FileManager.default.fileExists(atPath: partial.path), "Kept during the quiet period")

        let swept = SessionFiles(audio: audio).removeOrphans(keeping: [session], now: later)
        XCTAssertEqual(swept.removed.map { URL(fileURLWithPath: $0).lastPathComponent }, ["mic-000000.partial.caf"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keptPartial.path), "Its sealed copy does not read")
        XCTAssertTrue(FileManager.default.fileExists(atPath: unsealedPartial.path), "No sealed copy: it holds the only audio")

        // A sealed path that is a link out of the folder is not a sealed copy, even if its target reads.
        let outside = root.appendingPathComponent("outside.caf")
        _ = try writePCM(outside, frames: 32_000)
        try FileManager.default.removeItem(at: try audio.url(for: unreadable))
        try FileManager.default.createSymbolicLink(at: try audio.url(for: unreadable), withDestinationURL: outside)
        _ = SessionFiles(audio: audio).removeOrphans(keeping: [session], now: later)
        XCTAssertTrue(FileManager.default.fileExists(atPath: keptPartial.path))
    }
}
