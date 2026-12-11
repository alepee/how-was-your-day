import Foundation
import HWYDCore

/// A shorter retention delay the user picked, and the sessions it would take the audio of at once.
struct RetentionChange: Identifiable, Equatable {
    let retention: AudioRetention
    let sessions: Int
    var id: Int { retention.rawValue }
}

/// Audio retention: the passes that erase expired audio, the user's own erasures, and the disk space audio takes.
extension AppModel {
    /// How often the app looks for expired audio while it runs. A pass also runs at launch.
    static let retentionInterval: Duration = .seconds(3600)

    /// Runs a pass now, then every `retentionInterval` while this store is shown.
    func startAudioRetention() {
        guard store != nil else { return }
        retentionPass?.cancel()
        let sweep = sessionLibrary.fileSweep
        retentionPass = Task(priority: .utility) { [weak self] in
            // Erasures take `pipeline.lock`, which the launch sweep of leftover files needs and does not wait for.
            await sweep?.value
            while !Task.isCancelled {
                await self?.runAudioRetention()
                // Cancelled while the pass ran (quit, workspace switch): ask for nothing more.
                if Task.isCancelled { return }
                self?.requestAudioCompaction()
                try? await Task.sleep(for: Self.retentionInterval)
            }
        }
    }

    /// Asks for the compaction of older audio. It waits in the work queue behind every other job and steps aside at
    /// its next chunk when one is asked, so it never shows as work in progress and never holds `pipeline.lock` while a
    /// job waits for it. Silent: a compaction already asked for goes on. In the request order, so a cancellation asked
    /// after it (`cancelProcessing` at quit, a workspace switch) stops it.
    func requestAudioCompaction() {
        enqueue { [weak self, coordinator] in
            await coordinator.request(.audioCompaction) { [weak self] in await self?.compactAudio() }
        }
    }

    /// Runs `body` with background work stopped at its next step and kept from starting, so `body` can take
    /// `pipeline.lock` at once. Background work starts again afterwards.
    func withBackgroundWorkHeld<T>(_ body: () async throws -> T) async throws -> T {
        await coordinator.holdBackground()
        do {
            let result = try await body()
            await coordinator.releaseBackground()
            return result
        } catch {
            await coordinator.releaseBackground()
            throw error
        }
    }

    /// Re-encodes sealed Linear PCM chunks as 16-bit FLAC in place, one chunk at a time. Runs as the `.audioCompaction`
    /// job: it stops between two chunks once cancelled, which the coordinator does when other work is asked, and is
    /// asked again later. Yields without waiting when another process holds `pipeline.lock`.
    func compactAudio() async {
        guard let store else { return }
        // The launch sweep of leftover files gives up while `pipeline.lock` is held, and is not retried: let it run first.
        await sessionLibrary.fileSweep?.value
        let candidates = recordings.filter { $0.hasAudio && !$0.isDemo && $0.state != .recording }
        var compactedAny = false
        defer { if compactedAny { refreshAudioUsageIfNeeded() } }
        for item in candidates {
            for chunk in item.audioChunks where !compactChunks.contains(chunk.relativePath) {
                // A workspace switch cancels this job; the check also covers a switch before the cancellation lands.
                if Task.isCancelled || self.store !== store { return }
                // Playback reads the files, and a capture that resumes writes into the folder.
                guard item.id != activeCaptureID, !(isPlaying && selectedID == item.id) else { break }
                switch await store.compactAudioChunk(chunk, of: item.id) {
                case .compacted: compactedAny = true; compactChunks.insert(chunk.relativePath)
                case .alreadyCompact: compactChunks.insert(chunk.relativePath)
                case .skipped: break
                case .busy: return
                }
            }
        }
    }

    /// Erases the audio whose delay is over. A session that still needs it waits for a later pass: work runs or waits on it,
    /// voices are left to name, it plays, or it is recording. Returns whether it erased and measured again.
    @discardableResult
    func runAudioRetention(now: Date = .now) async -> Bool {
        let due = AudioRetentionPolicy.due(recordings, retention: audioRetention, now: now, isBlocked: retentionHeld)
        guard !due.isEmpty else { return false }
        for item in due { await enqueued { [weak self] in await self?.eraseAudio(of: item.id, now: now, requested: false) } }
        await measureAudio(now: now)
        return true
    }

    /// The session still needs its audio: it records, plays, has work running or waiting, failed, or has voices to name.
    func retentionHeld(_ item: Recording) -> Bool {
        item.id == activeCaptureID || sessionMark(for: item) != nil || (isPlaying && selectedID == item.id)
    }
    /// The session is due under the delay in force now, as it is now. A pass checks it again just before erasing:
    /// the delay, playback or voices may have changed since the pass listed it.
    private func isDue(_ id: UUID, now: Date) -> Bool {
        guard let item = recordings.first(where: { $0.id == id }) else { return false }
        return !AudioRetentionPolicy.due([item], retention: audioRetention, now: now, isBlocked: retentionHeld).isEmpty
    }

    /// Asks to change the delay. One that would erase audio at once waits for `confirmRetentionChange`.
    func requestAudioRetention(_ retention: AudioRetention, now: Date = .now) {
        guard retention != audioRetention else { return }
        let before = Set(AudioRetentionPolicy.due(recordings, retention: audioRetention, now: now).map(\.id))
        // The same sessions a pass would erase: held ones wait, so they are not counted.
        let erased = AudioRetentionPolicy.due(recordings, retention: retention, now: now, isBlocked: retentionHeld).filter { !before.contains($0.id) }.count
        if erased > 0 { retentionChange = RetentionChange(retention: retention, sessions: erased); return }
        applyAudioRetention(retention)
    }
    func confirmRetentionChange() {
        guard let change = retentionChange else { return }
        retentionChange = nil
        applyAudioRetention(change.retention, refresh: false)
        // The new delay changes which sessions the list shows: measure once, after the erasures when there are some.
        Task { if !(await runAudioRetention()) { await measureAudio() } }
    }
    private func applyAudioRetention(_ retention: AudioRetention, refresh: Bool = true) {
        audioRetention = retention
        workspace.settings.set(retention, for: .audioRetention)
        if refresh { refreshAudioUsageIfNeeded() }
    }

    func openSession(_ id: UUID) {
        guard let item = recordings.first(where: { $0.id == id }) else { return }
        select(item)
    }

    func requestEraseAudio(id: UUID) {
        guard let item = recordings.first(where: { $0.id == id }) else { return }
        requestEraseAudio(item)
    }

    func requestEraseAudio(_ item: Recording) {
        guard item.hasAudio, !item.isDemo, item.state != .recording else { return }
        eraseAudioCandidate = item
    }
    func eraseAudioConfirmed() {
        guard let item = eraseAudioCandidate else { return }
        eraseAudioCandidate = nil
        // In the request order, so no job for this session can be requested between the check and the erasure.
        enqueue { [weak self] in
            await self?.eraseAudio(of: item.id, now: .now, requested: true)
            await self?.measureAudio()
        }
    }

    /// Keeps the waveform of the session, then erases its audio. Work on the session holds it back; a pass tries again later,
    /// and the user is told when they asked.
    private func eraseAudio(of id: UUID, now: Date, requested: Bool) async {
        guard id != activeCaptureID, let item = recordings.first(where: { $0.id == id }), item.hasAudio, requested || isDue(id, now: now) else { return }
        guard await coordinator.snapshot.jobs(for: id).isEmpty else {
            if requested { notifier.notify(.refusal(.sessionInUse)) }
            return
        }
        if let audio { _ = try? await waveformReader.read(chunks: item.audioChunks, audio: audio, duration: item.duration) }
        // The waveform took time: the user may have kept the audio, started playing it or given work to the session.
        if requested { if isPlaying && selectedID == id { stopPlayback() } }
        else if !isDue(id, now: now) { return }
        guard await coordinator.snapshot.jobs(for: id).isEmpty else {
            if requested { notifier.notify(.refusal(.sessionInUse)) }
            return
        }
        do {
            // Compaction steps aside first: it takes the same lock.
            guard let erasure = try await withBackgroundWorkHeld({ try await sessionLibrary.eraseAudio(id, now: now) }) else {
                if requested { notifier.notify(.refusal(.sessionInUse)) }
                return
            }
            if let files = erasure.files, !files.isComplete {
                notifier.notify(.error(String(localized: "\(files.failures.count) fichier(s) audio n’ont pas pu être effacés.")
                    + " " + (files.failures.first.map { "\($0.path) : \($0.reason)" } ?? "")))
            }
            if selectedID == id, let erased = recordings.first(where: { $0.id == id }) { await loadWaveforms(for: erased) }
        } catch { notifier.notify(.error(error.localizedDescription)) }
    }

    /// Why `item` still keeps its audio past the current retention delay, or nil when it is within the delay or has no audio.
    /// Sessions within the delay return before their mark is worked out.
    func audioRetentionHold(for item: Recording, now: Date = .now) -> AudioRetentionHold? {
        guard item.id != activeCaptureID, AudioRetentionPolicy.isPastDelay(item, retention: audioRetention, now: now) else { return nil }
        let mark = sessionMark(for: item)
        let isProcessing = switch mark {
        case .working, .waiting: true
        case .failed, .voicesToName, nil: false
        }
        return AudioRetentionPolicy.hold(
            of: item,
            retention: audioRetention,
            now: now,
            isProcessing: isProcessing,
            isPlaying: isPlaying && selectedID == item.id,
            transcriptionFailed: mark == .failed
        )
    }

    /// Re-measures audio storage while Settings › Data shows it; the page measures again when it reappears. Requests
    /// made in the same main-actor turn (a burst of job updates, playback stopping then starting) share one measurement.
    func refreshAudioUsageIfNeeded() {
        guard store != nil, showSettings && settingsCategory == .data, !audioUsageRefreshQueued else { return }
        audioUsageRefreshQueued = true
        Task { [weak self] in
            self?.audioUsageRefreshQueued = false
            await self?.measureAudio()
        }
    }

    /// Measures the disk space audio takes, off the main actor. A newer measurement cancels this one's scan.
    func measureAudio(now: Date = .now) async {
        guard let audio = store?.audio else { return }
        audioUsageScan?.cancel()
        let sessions = recordings.filter { $0.hasAudio && !$0.isDemo }
        var holds: [UUID: AudioRetentionHold] = [:]
        for item in sessions {
            if let hold = audioRetentionHold(for: item, now: now) { holds[item.id] = hold }
        }
        audioUsageRevision += 1
        let revision = audioUsageRevision
        let scan = Task.detached(priority: .utility) { AudioUsage.measure(sessions, audio: audio, holds: holds, now: now) }
        audioUsageScan = scan
        let measured = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
        guard revision == audioUsageRevision else { return }
        audioUsageScan = nil
        if let measured { audioUsage = measured }
    }
}

/// The disk space audio takes, by age of the sessions, on the thresholds the retention offers.
struct AudioUsage: Equatable, Sendable {
    struct Band: Equatable, Sendable, Identifiable {
        /// 0 for the newest sessions, 3 for the oldest.
        let rank: Int
        let title: String
        let bytes: Int64
        var id: String { title }
    }
    /// A session past the retention delay that still keeps its audio on disk.
    struct Retained: Equatable, Sendable, Identifiable {
        let id: UUID
        let title: String
        let date: Date
        let bytes: Int64
        let hold: AudioRetentionHold
    }
    /// Everything under the audio folder, leftovers included.
    let total: Int64
    let sessions: Int
    /// Newest first; empty bands are left out.
    let bands: [Band]
    /// Sessions past the current retention delay that still keep their audio, oldest first.
    let retained: [Retained]

    init(total: Int64, sessions: Int, bands: [Band], retained: [Retained] = []) {
        self.total = total
        self.sessions = sessions
        self.bands = bands
        self.retained = retained
    }

    /// Nil when the task running it is cancelled: a newer measurement replaces it.
    static func measure(_ sessions: [Recording], audio: DataDirectoryAudio, holds: [UUID: AudioRetentionHold] = [:], now: Date) -> AudioUsage? {
        let limits: [(Double, String)] = [(7, String(localized: "7 derniers jours")), (30, String(localized: "8 à 30 jours")),
                                          (90, String(localized: "31 à 90 jours")), (.infinity, String(localized: "Plus de 90 jours"))]
        var bytes = [Int64](repeating: 0, count: limits.count)
        var retained: [(endDate: Date, item: Retained)] = []
        for item in sessions {
            if Task.isCancelled { return nil }
            let age = now.timeIntervalSince(item.endDate) / 86400
            let index = limits.firstIndex { age <= $0.0 } ?? limits.count - 1
            var itemBytes: Int64 = 0
            for chunk in item.audioChunks {
                guard let url = try? audio.url(for: chunk),
                      let size = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize else { continue }
                itemBytes += Int64(size)
            }
            bytes[index] += itemBytes
            if let hold = holds[item.id] {
                retained.append((item.endDate, Retained(id: item.id, title: item.title, date: item.startedAt, bytes: itemBytes, hold: hold)))
            }
        }
        let bands = limits.indices.filter { bytes[$0] > 0 }.map { Band(rank: $0, title: limits[$0].1, bytes: bytes[$0]) }
        let sortedRetained = retained
            .sorted { $0.endDate != $1.endDate ? $0.endDate < $1.endDate : $0.item.id.uuidString < $1.item.id.uuidString }
            .map(\.item)
        if Task.isCancelled { return nil }
        return AudioUsage(total: SessionFiles(audio: audio).audioSize(), sessions: sessions.count, bands: bands, retained: sortedRetained)
    }
}
