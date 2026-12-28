import CoreGraphics
import Foundation
import Observation

/// What one attempt at reading the text of an image gave.
public enum ImageTextOutcome: Equatable, Sendable {
    /// Lines in reading order, as displayed in the image.
    case text(String)
    /// The image was read and shows no text.
    case noText
    /// This image could not be read.
    case failed
    /// Nothing can be read for now, whatever the image. It does not count as an attempt.
    case unavailable
}

/// Reads the text displayed in an image, on this Mac. An adapter owns its availability: callers
/// only ask, and `unavailable` means "not now".
///
/// Adapters: `VisionImageTextReader` (the installed app, wrapped in `BoundedImageTextReader`) and
/// `FixedImageTextReader` (examples, previews, checks and tests).
public protocol ImageTextReader: Sendable {
    func read(_ png: Data) async -> ImageTextOutcome
}

/// Always gives the same answer, and reads nothing.
public struct FixedImageTextReader: ImageTextReader {
    public let outcome: ImageTextOutcome
    public init(_ outcome: ImageTextOutcome = .unavailable) { self.outcome = outcome }
    public func read(_ png: Data) async -> ImageTextOutcome { outcome }
}

/// Runs another reader at low priority, one image at a time, and never makes the caller wait for
/// longer than the limit. A cancelled caller is answered at once; the reading under way then ends
/// on its own, and the next one waits for it.
public actor BoundedImageTextReader: ImageTextReader {
    private enum Ending { case read(ImageTextOutcome), expired, cancelled }
    /// Preparing the system's model can take half a minute the first time.
    public static let limit: Duration = .seconds(120)

    private let reader: any ImageTextReader
    private let expiry: @Sendable () async throws -> Void
    private var current: Task<ImageTextOutcome, Never>?
    /// The reading under way passed the limit: nothing else is asked until it ends.
    private var isOverdue = false

    /// `expiry` returns once the limit is over; tests replace it.
    public init(_ reader: any ImageTextReader, expiry: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: BoundedImageTextReader.limit) }) {
        self.reader = reader; self.expiry = expiry
    }

    public func read(_ png: Data) async -> ImageTextOutcome {
        while let current {
            guard !isOverdue, case .read = await ending(of: current) else { return .unavailable }
        }
        let work = Task.detached(priority: .utility) { [reader] in
            let outcome = await reader.read(png)
            await self.finished()
            return outcome
        }
        current = work
        switch await ending(of: work) {
        case .read(let outcome): return outcome
        case .cancelled: return .unavailable
        case .expired: isOverdue = current != nil; return .failed
        }
    }

    private func finished() { current = nil; isOverdue = false }

    private func ending(of work: Task<ImageTextOutcome, Never>) async -> Ending {
        let (endings, continuation) = AsyncStream.makeStream(of: Ending.self)
        let expiry = expiry
        // Same priority as the work: waiting for it must not raise it.
        let reading = Task.detached(priority: .utility) { continuation.yield(.read(await work.value)) }
        let timer = Task.detached(priority: .utility) { if (try? await expiry()) != nil { continuation.yield(.expired) } }
        defer { reading.cancel(); timer.cancel() }
        // The stream ends early when the caller is cancelled.
        for await ending in endings { return ending }
        return .cancelled
    }
}

/// One line found in an image, with its place in pixels from the top left corner.
public struct ImageTextLine: Equatable, Sendable {
    public var text: String
    public var frame: CGRect
    public init(text: String, frame: CGRect) { self.text = text; self.frame = frame }

    /// `lines` completed with those of `closer`, a reading of the same image part by part, that it
    /// missed: the small text of a large screenshot. A line already covered is not repeated.
    public static func completing(_ lines: [ImageTextLine], with closer: [ImageTextLine]) -> [ImageTextLine] {
        var result = lines, added: [ImageTextLine] = []
        for line in closer {
            let area = line.frame.width * line.frame.height
            guard area > 0, !(result + added).contains(where: {
                let shared = $0.frame.intersection(line.frame)
                return !shared.isNull && shared.width * shared.height > 0.3 * area
            }) else { continue }
            added.append(line)
        }
        result += added.sorted { $0.frame.minY == $1.frame.minY ? $0.frame.minX < $1.frame.minX : $0.frame.minY < $1.frame.minY }
        return result
    }
}

/// The rules every text read from an image follows, wherever it goes. It is someone else's content:
/// a screen, a slide, a message. It is stored cleaned and capped, and always shown as such.
public enum NoteImageText {
    /// What is kept of one image.
    public static let maximumCharacters = 8_000
    /// Attempts at reading one image, all launches together.
    public static let maximumAttempts = 3

    /// `raw` without invisible characters or empty lines, capped. Nil when nothing readable is left.
    public static func cleaned(_ raw: String) -> String? {
        let lines = raw.components(separatedBy: .newlines).compactMap { line -> String? in
            let visible = String(String.UnicodeScalarView(line.unicodeScalars.map { scalar in
                switch scalar.properties.generalCategory {
                case .control: Unicode.Scalar(0x20)
                default: scalar
                }
            }.filter { scalar in
                switch scalar.properties.generalCategory {
                case .format, .privateUse, .surrogate, .unassigned: false
                default: true
                }
            }))
            let words = visible.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return words.isEmpty ? nil : words
        }
        guard !lines.isEmpty else { return nil }
        return capped(lines.joined(separator: "\n"), at: maximumCharacters)
    }

    static func capped(_ text: String, at limit: Int) -> String {
        text.count <= limit ? text : text.prefix(max(0, limit - 1)) + "…"
    }
}

/// Where the reading of an image ended. An image not read yet has none.
public enum NoteImageReading: Equatable, Sendable {
    case text(String)
    /// Read; the image shows no text.
    case noText
    /// Given up after `NoteImageText.maximumAttempts`.
    case failed
}

/// Keeps what was read in the note images, apart from the sessions: a reading never changes a
/// session, its revision, its notes or its summary. A text leaves with its image or its session.
///
/// Adapters: `SessionStore` and `InMemoryNoteImageTextStore` (examples, previews, tests).
public protocol NoteImageTextStore: Sendable {
    /// Every finished reading of `images`, the images the sessions hold now. The others are forgotten.
    func imageReadings(keeping images: Set<UUID>) async throws -> [UUID: NoteImageReading]
    /// Counts an attempt, before it starts, so an image that crashes the app is not tried forever.
    /// False when the image has nothing to read: not in the saved notes of `session`, read already, or given up.
    func beginReading(_ image: UUID, in session: UUID) async throws -> Bool
    /// Keeps the outcome of a reading begun. False when the image left the notes, or its session was
    /// deleted, meanwhile: nothing is kept.
    func finishReading(_ image: UUID, as outcome: ImageTextOutcome) async throws -> Bool
}

public actor InMemoryNoteImageTextStore: NoteImageTextStore {
    private var attempts: [UUID: Int] = [:]
    private var readings: [UUID: NoteImageReading] = [:]
    public init(_ readings: [UUID: NoteImageReading] = [:]) { self.readings = readings }
    public func imageReadings(keeping images: Set<UUID>) -> [UUID: NoteImageReading] {
        readings = readings.filter { images.contains($0.key) }
        return readings
    }
    public func beginReading(_ image: UUID, in session: UUID) -> Bool {
        guard readings[image] == nil else { return false }
        attempts[image, default: 0] += 1
        return true
    }
    public func finishReading(_ image: UUID, as outcome: ImageTextOutcome) -> Bool {
        switch outcome {
        case .text(let text): readings[image] = .text(text)
        case .noText: readings[image] = .noText
        case .failed: if attempts[image, default: 0] >= NoteImageText.maximumAttempts { readings[image] = .failed }
        case .unavailable: attempts[image, default: 1] -= 1
        }
        return true
    }
}

/// The text of the note images of one set of sessions: what was read, and the reading of the rest,
/// one image at a time. The caller chooses the moment (`WorkJob.imageReading`, or a summary about
/// to be written); a failure leaves the notes, the exports and the summary as they are.
@MainActor @Observable public final class NoteImageTexts {
    public private(set) var readings: [UUID: NoteImageReading] = [:]
    /// No image is started while true, whoever asks: a recording runs. What was read before is still given.
    @ObservationIgnored public var isPaused = false
    @ObservationIgnored private let store: any NoteImageTextStore
    @ObservationIgnored private let images: any NoteImageStore
    @ObservationIgnored private let reader: any ImageTextReader
    /// Tried without success since launch: the next launch may try again.
    @ObservationIgnored private var attempted: Set<UUID> = []

    public init(store: any NoteImageTextStore = InMemoryNoteImageTextStore(), images: any NoteImageStore = InMemoryNoteImageStore(),
                reader: any ImageTextReader = FixedImageTextReader()) {
        self.store = store; self.images = images; self.reader = reader
    }

    /// Takes what was read before, for the images `recordings` hold.
    public func load(for recordings: [Recording]) async {
        let held = Set(recordings.flatMap(\.noteEntries).compactMap(\.image?.id))
        guard let stored = try? await store.imageReadings(keeping: held) else { return }
        readings.merge(stored) { current, _ in current }
    }

    public func text(of image: NoteImage) -> String? {
        if case .text(let text) = readings[image.id] { text } else { nil }
    }
    /// The texts already read in the images `recording` holds, by image.
    public func texts(of recording: Recording) -> [UUID: String] {
        var texts: [UUID: String] = [:]
        for image in recording.noteEntries.compactMap(\.image) { texts[image.id] = text(of: image) }
        return texts
    }
    /// An image of the session's notes shows `query`, on one line or across several.
    public func matches(_ query: String, in recording: Recording) -> Bool {
        recording.noteEntries.contains { entry in
            entry.image.flatMap(text(of:))?.replacingOccurrences(of: "\n", with: " ").localizedStandardContains(query) == true
        }
    }

    public func hasUnread(in recordings: [Recording]) -> Bool { next(in: recordings, skipping: []) != nil }

    private func next(in recordings: [Recording], skipping skipped: Set<UUID>) -> (session: UUID, image: NoteImage)? {
        for recording in recordings {
            for image in recording.noteEntries.compactMap(\.image)
            where readings[image.id] == nil && !attempted.contains(image.id) && !skipped.contains(image.id) { return (recording.id, image) }
        }
        return nil
    }

    /// Reads the images not read yet, in the order of the sessions, until none is left, the task is
    /// cancelled or readings are paused. What is left is read by a later call, or the next launch.
    public func readUnread(in recordings: @MainActor () -> [Recording]) async {
        var skipped = Set<UUID>()
        while !Task.isCancelled, !isPaused, let (session, image) = next(in: recordings(), skipping: skipped) {
            if await read(image, in: session) == .unavailable { return }
            // Not saved yet, or gone.
            if readings[image.id] == nil { skipped.insert(image.id) }
        }
    }

    /// The texts of the images of `recording`, after reading those not read yet, unless paused.
    public func readTexts(of recording: Recording) async -> [UUID: String] {
        await readUnread(in: { [recording] })
        return texts(of: recording)
    }

    /// Nil when there was nothing to read or to keep.
    @discardableResult
    private func read(_ image: NoteImage, in session: UUID) async -> ImageTextOutcome? {
        guard (try? await store.beginReading(image.id, in: session)) == true else { return nil }
        var outcome = ImageTextOutcome.failed
        if let png = await images.data(of: image, in: session) { outcome = await reader.read(png) }
        if case .text(let raw) = outcome { outcome = NoteImageText.cleaned(raw).map(ImageTextOutcome.text) ?? .noText }
        guard (try? await store.finishReading(image.id, as: outcome)) == true else { attempted.insert(image.id); return nil }
        switch outcome {
        case .text(let text): readings[image.id] = .text(text)
        case .noText: readings[image.id] = .noText
        case .failed: attempted.insert(image.id)
        case .unavailable: break
        }
        return outcome
    }
}
