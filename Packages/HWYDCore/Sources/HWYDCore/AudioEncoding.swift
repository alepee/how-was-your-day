import AVFoundation
import Foundation

/// Canonical on-disk audio formats for HWYD sessions (16 kHz mono CAF).
///
/// Open partial chunks use uncompressed 16-bit Linear PCM so a crash mid-recording still leaves a
/// readable file (`AudioRecovery`). Sealed, recovered, trimmed and compacted chunks use 16-bit FLAC
/// inside CAF: lossless at 16 bits, sample-accurate seeking, directly readable by `AVAudioFile` and
/// `SpeechAnalyzer`, and roughly 5x smaller than the earlier 32-bit Float PCM chunks.
public enum AudioEncoding {
    public static let sampleRate: Double = 16_000
    public static let channels: AVAudioChannelCount = 1
    /// Core Audio's FLAC encoder uses 4608-frame blocks (~0.288 s at 16 kHz) and miscomputes CAF
    /// packet frame counts on files shorter than one full block. Chunks shorter than this threshold
    /// (at most ~9 KB) stay 16-bit Linear PCM.
    public static let minimumFLACFrames: AVAudioFramePosition = 4_608

    /// Uncompressed 16-bit Linear PCM settings for `.partial.caf` files still being recorded, and
    /// for tiny sealed chunks shorter than `minimumFLACFrames`.
    public static var partialSettings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: Int(channels),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
    }

    /// 16-bit FLAC settings for sealed `.caf` chunks. Always open `AVAudioFile(forWriting:)` with
    /// `commonFormat: .pcmFormatInt16` so Core Audio encodes 16-bit rather than 24-bit FLAC.
    public static var sealedSettings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatFLAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: Int(channels),
            AVEncoderBitDepthHintKey: 16
        ]
    }

    /// Underlying Core Audio format identifier of an audio file (e.g. `kAudioFormatFLAC`, `kAudioFormatLinearPCM`).
    public static func formatID(of url: URL) throws -> AudioFormatID {
        let file = try AVAudioFile(forReading: url)
        return file.fileFormat.streamDescription.pointee.mFormatID
    }

    /// True when `url` is a regular, 16 kHz mono Linear PCM file (32-bit float or 16-bit int) long
    /// enough to benefit from 16-bit FLAC encoding (`>= minimumFLACFrames`). Symbolic links always
    /// return false.
    public static func isCompactablePCM(_ url: URL) throws -> Bool {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attributes[.type] as? FileAttributeType) == .typeRegular else { return false }
        let file = try AVAudioFile(forReading: url)
        let format = file.fileFormat.streamDescription.pointee
        return format.mFormatID == kAudioFormatLinearPCM
            && file.processingFormat.sampleRate == sampleRate
            && file.processingFormat.channelCount == channels
            && file.length >= minimumFLACFrames
    }

    /// Encodes `source` (or a slice of it) as a synchronized, verified 16-bit CAF at `destination`:
    /// 16-bit FLAC when at least `minimumFLACFrames` long, or 16-bit Linear PCM for tiny trailing
    /// slices. Removes `destination` on failure or cancellation. Returns the number of frames written.
    @discardableResult
    public static func encodeFLAC(from source: URL, startFrame: AVAudioFramePosition = 0,
                                  frameCount: AVAudioFramePosition? = nil, to destination: URL) throws -> AVAudioFramePosition {
        let input = try AVAudioFile(forReading: source, commonFormat: .pcmFormatInt16, interleaved: false)
        guard input.processingFormat.sampleRate == sampleRate, input.processingFormat.channelCount == channels else {
            throw TranscriptionError.invalidAudio
        }
        let endFrame = min(input.length, frameCount.map { startFrame + $0 } ?? input.length)
        guard startFrame >= 0, endFrame > startFrame else { throw TranscriptionError.invalidAudio }
        let expected = endFrame - startFrame
        let useFLAC = expected >= minimumFLACFrames
        do {
            try writeEncoded(from: input, startFrame: startFrame, frameCount: expected,
                             settings: useFLAC ? sealedSettings : partialSettings, to: destination)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            let handle = try FileHandle(forWritingTo: destination)
            try handle.synchronize()
            try handle.close()
            let verified = try AVAudioFile(forReading: destination)
            let expectedFormat: AudioFormatID = useFLAC ? kAudioFormatFLAC : kAudioFormatLinearPCM
            guard verified.length == expected,
                  verified.fileFormat.streamDescription.pointee.mFormatID == expectedFormat else {
                throw CocoaError(.fileWriteUnknown)
            }
            return expected
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func writeEncoded(from input: AVAudioFile, startFrame: AVAudioFramePosition,
                                     frameCount: AVAudioFramePosition, settings: [String: Any], to destination: URL) throws {
        let output = try AVAudioFile(forWriting: destination, settings: settings,
                                     commonFormat: .pcmFormatInt16, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 8192) else {
            throw CocoaError(.fileReadUnknown)
        }
        input.framePosition = startFrame
        var written: AVAudioFramePosition = 0
        while written < frameCount {
            try Task.checkCancellation()
            let count = AVAudioFrameCount(min(Int64(buffer.frameCapacity), frameCount - written))
            try input.read(into: buffer, frameCount: count)
            guard buffer.frameLength > 0 else { throw CocoaError(.fileReadCorruptFile) }
            try output.write(from: buffer)
            written += Int64(buffer.frameLength)
        }
    }

    /// Re-encodes a sealed 16 kHz mono Linear PCM `.caf` in place as 16-bit FLAC, preserving its path
    /// and modification date. Returns true when the file was compacted, false when it was already
    /// compressed or ineligible. Never touches `.partial.caf` files or symbolic links.
    @discardableResult
    public static func compactIfPCM(at url: URL) throws -> Bool {
        guard !url.lastPathComponent.hasSuffix(".partial.caf"), try isCompactablePCM(url) else { return false }
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let staging = url.deletingLastPathComponent().appendingPathComponent(".compact-\(UUID().uuidString).caf")
        do {
            try encodeFLAC(from: url, to: staging)
            if let modified {
                try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: staging.path)
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: staging)
            return true
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }
}
