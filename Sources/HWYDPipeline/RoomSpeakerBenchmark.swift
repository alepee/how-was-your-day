import FluidAudio
import Foundation
import HWYDCore

struct RoomSpeakerConstraint: Encodable {
    var minimum: Int? = nil
    var maximum: Int? = nil
    var exact: Int? = nil
}

/// Diagnostic instrumentation only. Reports are a whitelist of anonymous interval aggregates.
enum RoomSpeakerBenchmark {
    struct Truth: Decodable {
        let voice: Int
        let start: Double
        let end: Double
    }

    struct Voice: Encodable {
        let source: HWYDCore.AudioSource
        let seconds: Double
        let status: String?
        let overlap: [Int: Double]?
        let purity: [Int: Double]?
        let coverage: [Int: Double]?
    }

    struct Stages: Encodable {
        let rule: RoomSpeakerConstraint
        let changedMicrophoneTurns: Bool
        let fluid: [Voice]
        let aligned: [Voice]
        let final: [Voice]
        let finalProtected: [Voice]
        let splitProposals: Int
        let merged: Int
        let unattributedSeconds: Double
    }

    static func run(_ input: TranscriptionResult, truth: [Truth]?, audio: any AudioLocator, workspace: PipelineWorkspace,
                    models: URL, output: URL, expected: Int) async throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("room-benchmark-\(UUID())")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: folder) }
        let prepared = try EchoCancellation.prepare(input.request, audio: audio, directory: folder)
        let rules: [RoomSpeakerConstraint] = [
            .init(), .init(maximum: expected + 2),
            .init(minimum: expected), .init(minimum: expected, maximum: expected + 2),
            .init(minimum: expected - 1), .init(minimum: expected - 1, maximum: expected + 2),
            .init(exact: expected),
        ]

        let diarizer = try await BenchmarkDiarizer(directory: models)
        var baseline: [String] = []
        var reports: [Stages] = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        for (index, rule) in rules.enumerated() {
            await diarizer.use(rule)
            let diarized = try await DiarizationStage.run(input, audio: audio, diarizer: diarizer, workingDirectory: folder,
                                                        microphoneOverride: prepared.microphone)
            let mic = diarized.turns.filter { $0.source == .mic }
            let signature = mic.map { "\($0.start) \($0.end) \($0.cluster)" }
            if index == 0 { baseline = signature }
            let changed = signature != baseline
            let standard = await VoiceProcessingStage.run(diarized.result, windows: diarized.windows, people: workspace.people,
                                                           audio: audio, prints: nil, directory: workspace.directory, audioOverrides: prepared.chunks).result
            let protected = changed
                ? await VoiceProcessingStage.run(diarized.result, windows: diarized.windows, people: workspace.people,
                                                 audio: audio, prints: nil, directory: workspace.directory, audioOverrides: prepared.chunks,
                                                 protectMicrophoneVoices: true).result
                : standard
            let fluid = Dictionary(grouping: diarized.turns) { SpeakerAlignment.clusterKey($0.cluster, $0.source) }
            let raw = fluid.keys.sorted().compactMap { key -> Voice? in
                guard let turns = fluid[key], let source = turns.first?.source else { return nil }
                return measure(source: source, spans: turns.map { .init(start: $0.start, end: $0.end) }, status: nil, truth: truth)
            }
            reports.append(.init(rule: rule, changedMicrophoneTurns: changed, fluid: raw,
                                 aligned: measure(diarized.result, truth: truth), final: measure(standard, truth: truth),
                                 finalProtected: measure(protected, truth: truth), splitProposals: standard.splitProposals?.count ?? 0,
                                 merged: standard.absorbedSpeakers?.count ?? 0,
                                 unattributedSeconds: VoiceCoherence.seconds(standard.segments.filter { $0.source == .mic && $0.speakerID == nil }
                                    .map { .init(start: $0.start, end: $0.end) })))
            try encoder.encode(reports).write(to: output, options: .atomic)
        }
    }

    private static func measure(_ result: TranscriptionResult, truth: [Truth]?) -> [Voice] {
        let groups = Dictionary(grouping: result.segments, by: \.speakerID)
        return (result.speakers ?? []).compactMap { speaker in
            guard let segments = groups[speaker.id], !segments.isEmpty else { return nil }
            return measure(source: speaker.source, spans: segments.map { .init(start: $0.start, end: $0.end) },
                           status: speaker.automatic?.rawValue, truth: truth)
        }
    }

    private static func measure(source: HWYDCore.AudioSource, spans: [VoiceCoherence.Span], status: String?, truth: [Truth]?) -> Voice {
        let union = VoiceCoherence.union(spans)
        let seconds = VoiceCoherence.seconds(union)
        guard let truth, source == .mic else {
            return Voice(source: source, seconds: seconds, status: status, overlap: nil, purity: nil, coverage: nil)
        }
        var totals: [Int: Double] = [:]
        var overlaps: [Int: Double] = [:]
        for turn in truth {
            totals[turn.voice, default: 0] += turn.end - turn.start
            let overlap = union.reduce(0.0) { $0 + max(0, min(turn.end, $1.end) - max(turn.start, $1.start)) }
            overlaps[turn.voice, default: 0] += overlap
        }
        return Voice(source: source, seconds: seconds, status: status, overlap: overlaps,
                     purity: overlaps.mapValues { seconds > 0 ? $0 / seconds : 0 },
                     coverage: Dictionary(uniqueKeysWithValues: overlaps.map { ($0.key, $0.value / totals[$0.key]!) }))
    }
}

/// The benchmark uses the same prepared features for every microphone rule. The system track
/// never takes a constraint, so its first result is reused. No prepared features reach disk.
private actor BenchmarkDiarizer: OfflineDiarizing {
    private let models: OfflineDiarizerModels
    private var rule = RoomSpeakerConstraint()
    private var microphone: PreparedDiarization?
    private var microphoneSource: DiskBackedAudioSampleSource?
    private var system: Diarization?

    init(directory: URL) async throws {
        ModelHub.offlineMode = true
        models = try await OfflineDiarizerModels.load(from: directory)
    }

    deinit { microphoneSource?.cleanup() }

    func use(_ constraint: RoomSpeakerConstraint) { rule = constraint }

    func diarize(file: URL, source: HWYDCore.AudioSource) async throws -> Diarization {
        var config = OfflineDiarizerConfig()
        config.exposeChunkEmbeddings = true
        if source == .system {
            if let system { return system }
            let manager = OfflineDiarizerManager(config: config)
            manager.initialize(models: models)
            let result = FluidDiarizer.analysis(try await manager.process(file), source: source)
            system = result
            return result
        }

        if let exact = rule.exact { config = config.withSpeakers(exactly: exact) }
        else { config = config.withSpeakers(min: rule.minimum, max: rule.maximum) }
        let manager = OfflineDiarizerManager(config: config)
        manager.initialize(models: models)
        if let microphone {
            return FluidDiarizer.analysis(try manager.cluster(microphone), source: source)
        }

        let converted = try AudioSourceFactory().makeDiskBackedSource(from: file, targetSampleRate: config.segmentation.sampleRate)
        microphoneSource = converted.source
        let prepared = try await manager.prepare(audioSource: converted.source, audioLoadingSeconds: converted.loadDuration)
        microphone = prepared
        return FluidDiarizer.analysis(try manager.cluster(prepared), source: source)
    }
}
