import AVFoundation
import HWYDCore

@MainActor enum PlaybackChecks {
    static func run(directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let audio = DataDirectoryAudio(directory: directory)
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        func chunk(_ name: String, _ source: AudioSource, _ start: Double, _ value: Float) throws -> AudioChunk {
            let file = try AVAudioFile(forWriting: directory.appendingPathComponent(name), settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
            buffer.frameLength = 1600
            for i in 0..<1600 { buffer.floatChannelData![0][i] = value * (i % 2 == 0 ? 1 : -1) }
            try file.write(from: buffer)
            return AudioChunk(source: source, relativePath: name, start: start, duration: 0.1)
        }
        // Unequal starts, a missing interval, and a CAF boundary. No hardware output.
        let chunks = try [chunk("mic1.caf", .mic, 0, 0.2), chunk("mic2.caf", .mic, 0.1, 0.2), chunk("sys.caf", .system, 0.1, 0.4)]
        let playback = SessionPlayback()
        try playback.start(chunks: chunks, audio: audio, at: 0, duration: 0.3, offline: true)
        let samples = try playback.renderForTesting(frames: 4096)
        func magnitude(_ samples: [Float], _ index: Int, _ expected: Float) throws {
            guard abs(abs(samples[index]) - expected) < 0.005 else {
                throw CaptureFailure(message: "Playback sample \(index): \(samples[index]), expected magnitude \(expected)")
            }
        }
        try magnitude(samples, 800, 0.1)
        try magnitude(samples, 2400, 0.3)
        try magnitude(samples, 3800, 0)
        playback.stop()
        try playback.start(chunks: chunks, audio: audio, at: 0.15, duration: 0.3, offline: true)
        playback.setAudible(.system, false)
        let muted = try playback.renderForTesting(frames: 512)
        try magnitude(muted, 400, 0.1)
        playback.setAudible(.system, true)
        playback.setAudible(.mic, false)
        let solo = try playback.renderForTesting(frames: 256)
        try magnitude(solo, 200, 0.2)
        playback.stop()
        try playback.start(chunks: chunks, audio: audio, at: 0.05, duration: 0.15, offline: true)
        let excerpt = try playback.renderForTesting(frames: 2048)
        try magnitude(excerpt, 400, 0.1)
        try magnitude(excerpt, 1200, 0.3)
        try magnitude(excerpt, 1800, 0)
        playback.stop()
        // One voice across a CAF boundary: two passages, a short gap, nothing from the other track.
        let voiceChunks = try [chunk("voice1.caf", .mic, 0, 0.25), chunk("voice2.caf", .mic, 0.1, 0.35), chunk("other.caf", .system, 0, 0.45)]
        let playlist = VoicePlaylist(spans: [.init(start: 0.02, end: 0.05), .init(start: 0.12, end: 0.15)], gap: 0.05)
        try playback.start(playlist: playlist, source: .mic, chunks: voiceChunks, audio: audio, offline: true)
        let voice = try playback.renderForTesting(frames: 2048)
        try magnitude(voice, 200, 0.125)
        try magnitude(voice, 900, 0)
        try magnitude(voice, 1500, 0.175)
        try magnitude(voice, 1900, 0)
        playback.stop()
        // Two-track evidence playlist: mixes mic and system in sync across passages, respects mute, and slices from passage 2.
        let evidenceChunks = try [chunk("ev-mic1.caf", .mic, 0, 0.2), chunk("ev-sys1.caf", .system, 0, 0.4),
                                  chunk("ev-mic2.caf", .mic, 0.1, 0.3), chunk("ev-sys2.caf", .system, 0.1, 0.1)]
        let evidenceList = VoicePlaylist(spans: [.init(start: 0.02, end: 0.05), .init(start: 0.12, end: 0.15)], gap: 0.05)
        try playback.start(playlist: evidenceList, sources: [.mic, .system], chunks: evidenceChunks, audio: audio, offline: true)
        let evidence = try playback.renderForTesting(frames: 2048)
        try magnitude(evidence, 200, 0.3)
        try magnitude(evidence, 900, 0)
        try magnitude(evidence, 1500, 0.2)
        try magnitude(evidence, 1900, 0)
        playback.stop()
        try playback.start(playlist: evidenceList.sliced(from: 1), sources: [.mic, .system], chunks: evidenceChunks, audio: audio, offline: true)
        playback.setAudible(.system, false)
        let jumped = try playback.renderForTesting(frames: 1024)
        try magnitude(jumped, 200, 0.15)
        try magnitude(jumped, 600, 0)
        playback.stop()
        let envelopes = try await WaveformReader().read(chunks: chunks, audio: audio, duration: 0.3, bins: 3)
        guard envelopes[.mic]?.peaks == [0.2, 0.2, 0], envelopes[.system]?.peaks == [0, 0.4, 0] else {
            throw CaptureFailure(message: "Waveform alignment failed")
        }
        let cachedReader = WaveformReader()
        let cached = try await cachedReader.read(chunks: chunks, audio: audio, duration: 0.3, bins: 3)
        let diskHits = await cachedReader.cacheHits
        guard diskHits == 1, cached[.mic]?.peaks == envelopes[.mic]?.peaks else { throw CaptureFailure(message: "Persistent waveform cache miss") }
        _ = try await cachedReader.read(chunks: chunks, audio: audio, duration: 0.3, bins: 3)
        let memoryHits = await cachedReader.cacheHits
        guard memoryHits == 2 else { throw CaptureFailure(message: "Memory waveform cache miss") }
        _ = try chunk("mic1.caf", .mic, 0, 0.7)
        let changed = try await cachedReader.read(chunks: chunks, audio: audio, duration: 0.3, bins: 3)
        guard changed[.mic]?.peaks.first == 0.7 else { throw CaptureFailure(message: "Stale waveform cache after audio change") }
        let model = AppModel(environment: try .synthetic(directory: directory))
        guard model.isTrackAudible(.mic), model.isTrackAudible(.system) else { throw CaptureFailure(message: "Default mix failed") }
        model.toggleSolo(.mic)
        guard model.isTrackAudible(.mic), !model.isTrackAudible(.system) else { throw CaptureFailure(message: "Solo failed") }
        model.toggleMute(.mic)
        guard !model.isTrackAudible(.mic) else { throw CaptureFailure(message: "Mute must override solo") }
        model.toggleSolo(.system)
        guard model.isTrackAudible(.system) else { throw CaptureFailure(message: "Multi-solo failed") }
        let flacRaw = directory.appendingPathComponent("flac.partial.caf")
        let flacURL = directory.appendingPathComponent("flac.caf")
        do {
            let file = try AVAudioFile(forWriting: flacRaw, settings: AudioEncoding.partialSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000)!
            buffer.frameLength = 8000
            for i in 0..<8000 { buffer.floatChannelData![0][i] = 0.3 * (i % 2 == 0 ? 1 : -1) }
            try file.write(from: buffer)
        }
        try AudioEncoding.encodeFLAC(from: flacRaw, to: flacURL)
        let flacChunk = AudioChunk(source: .mic, relativePath: "flac.caf", start: 0, duration: 0.5)
        try playback.start(chunks: [flacChunk], audio: audio, at: 0.2, duration: 0.5, offline: true)
        let flacRendered = try playback.renderForTesting(frames: 1024)
        try magnitude(flacRendered, 500, 0.15)
        playback.stop()
        print("Offline playback: synchronized mix, CAF boundary, gap, seek, mute, solo, voice playlist, FLAC and real waveforms: PASS")
    }
}
