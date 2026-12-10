import Foundation
import CryptoKit

public struct SummaryDecision: Codable, Equatable, Sendable {
    public var text: String
    public var evidence_segment_ids: [UUID]
}
public struct SummaryAction: Codable, Equatable, Sendable {
    public var text: String
    public var assignee_name: String? = nil
    public var assignee_person_id: UUID?
    public var due_date: String?
    public var evidence_segment_ids: [UUID]
}
public struct SummaryTopic: Codable, Equatable, Sendable {
    public var title: String
    public var text: String
    public var evidence_segment_ids: [UUID]
}
/// Context an agent adds from its own knowledge of the user, with the sources it consulted.
public struct SummaryContextNote: Codable, Equatable, Sendable {
    public var title: String
    public var text: String
    public var sources: [String]
    public init(title: String, text: String, sources: [String]) { self.title = title; self.text = text; self.sources = sources }
}
public struct SummaryContent: Codable, Equatable, Sendable {
    public var overview: String
    public var decisions: [SummaryDecision]
    public var action_items: [SummaryAction]
    // Optional for decoding summaries saved before summary-v4.
    public var key_points: [SummaryTopic]? = nil
    public var details: [SummaryTopic]? = nil
    /// Agent mode only: links to the user's own context (people, projects, earlier decisions).
    /// Kept apart from the session content, which only reports what was said.
    public var context: [SummaryContextNote]? = nil
    /// Original transcript passages cited by the summary agent for spoken recording consent.
    public var suggestedTrim: RecordingTrim? = nil
    public var recordingConsentSegmentIDs: [UUID]? = nil
    /// The summary as Markdown, French by default (summaries written before the language preference).
    public var markdown: String { markdown(in: .french) }
    /// The summary as Markdown, with the headings of the language it was written in.
    public func markdown(in language: SummaryLanguage) -> String {
        let words = SummaryVocabulary(language)
        var text = "## " + words.heading(.overview)! + "\n\n" + overview
        for point in key_points ?? [] { text += "\n\n### " + point.title + "\n\n" + point.text }
        if !decisions.isEmpty { text += "\n\n## " + words.heading(.decisions)! + "\n\n" + decisions.map { "- " + $0.text }.joined(separator: "\n") }
        if !action_items.isEmpty { text += "\n\n## " + words.heading(.actions)! + "\n\n" + action_items.map { "- " + ($0.assignee_name.map { $0 + words.assigneeSeparator } ?? "") + $0.text + ($0.due_date.map { " (" + $0 + ")" } ?? "") }.joined(separator: "\n") }
        if let details, !details.isEmpty {
            text += "\n\n## " + words.heading(.details)!
            for topic in details { text += "\n\n### " + topic.title + "\n\n" + topic.text }
        }
        if let context, !context.isEmpty {
            text += "\n\n## " + words.heading(.context)!
            for note in context {
                text += "\n\n### " + note.title + "\n\n" + note.text
                if !note.sources.isEmpty { text += "\n\n" + words.sources + note.sources.joined(separator: ", ") }
            }
        }
        return text
    }
}
public struct SummaryProvenance: Codable, Equatable, Sendable {
    public var provider: String
    public var model: String
    public var promptVersion: String
    public var promptHash: String
    public var generatedAt: Date
    public var transcriptVersion: Int
    public var inputHash: String
    public var structured: SummaryContent
    /// Language code the summary was written in (`fr`, `en`). Nil for summaries written before the
    /// language preference, which are French.
    public var language: String? = nil
    /// True when the user's session notes were handed to the writer, so an export can warn about them.
    /// Nil for summaries written without notes and for those written before notes were sent.
    public var usedNotes: Bool? = nil
    /// The model chosen in the settings when the agent no longer offered it, so the summary was
    /// written with the agent's own default instead. Nil when the chosen model was used, or none was.
    public var unavailableModel: String? = nil
    public var summaryLanguage: SummaryLanguage { SummaryLanguage(code: language) }
    /// The structured summary as Markdown, in its own language.
    public var markdown: String { structured.markdown(in: summaryLanguage) }
}
/// What a summary run reports while it works.
public struct SummaryProgress: Sendable {
    public let stage: String
    public let completed: Int
    public let total: Int
    public let cached: Bool
}
public enum SummaryFailure: LocalizedError {
    case noTranscript, stale, unreliableContent
    case invalidContent(String)
    public var errorDescription: String? {
        switch self {
        case .unreliableContent: String(localized: "La synthèse contient des copies de passages ou des références internes. Elle n’a pas été enregistrée. Essayez un autre modèle.", bundle: .hwyd)
        case .invalidContent(let reason): String(localized: "Le modèle a renvoyé une synthèse incohérente : \(reason). Aucun résultat n’a été enregistré.", bundle: .hwyd)
        case .noTranscript: String(localized: "Un transcript est nécessaire pour générer une synthèse.", bundle: .hwyd)
        case .stale: String(localized: "La session a changé pendant la génération. Relancez la synthèse.", bundle: .hwyd)
        }
    }
}
/// Language a summary is written in. It follows the user's language preference. Source passages,
/// identifiers, labels, timestamps, dates and schema field names are never translated.
public enum SummaryLanguage: String, Sendable, CaseIterable {
    case french
    case english
}
/// Checks shared by every summary: the fingerprint of what was summarized, and the validation of a draft.
public enum SummaryPipeline {
    public static func inputHash(_ recording: Recording) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(SummaryInputFingerprint(title: recording.title, notes: recording.notes, noteEntries: recording.noteEntries.isEmpty ? nil : recording.noteEntries, segments: recording.heardSegments, speakers: recording.speakers, boundaries: recording.boundaries))).map { String(format: "%02x", $0) }.joined()
    }
    /// Heuristics reject known failure modes, not a proof of semantic faithfulness.
    static func validateQuality(_ result: SummaryContent, segments: [TranscriptSegment]) throws {
        func normalized(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        }
        let fields = [result.overview] + result.decisions.map(\.text) + result.action_items.map(\.text) + ((result.key_points ?? []) + (result.details ?? [])).flatMap { [$0.title, $0.text] }
        guard result.overview.count <= 2500, result.decisions.count <= 32, result.action_items.count <= 64,
              !fields.contains(where: { $0.range(of: #"(?i)\bsegments?\s+S[0-9]+\b"#, options: .regularExpression) != nil }) else { throw SummaryFailure.unreliableContent }
        for action in result.action_items {
            let text = normalized(action.text)
            guard action.text.count <= 240, !["aucune action", "pas d action", "pas de tache", "no action", "no task"].contains(where: { text.hasPrefix($0) }) else { throw SummaryFailure.unreliableContent }
            if text.split(separator: " ").count >= 14 && segments.contains(where: { normalized($0.text).contains(text) }) { throw SummaryFailure.unreliableContent }
        }
        let actions = result.action_items.map { normalized($0.text) + "|" + ($0.assignee_name ?? "") }
        guard Set(actions).count == actions.count else { throw SummaryFailure.unreliableContent }
    }

    public static func validate(_ result: SummaryContent, segments: [TranscriptSegment], speakers: [Speaker] = [], maximumEvidenceReferences: Int = 3, maximumDetails: Int = 16) throws {
        func fail(_ reason: String) -> SummaryFailure { .invalidContent(reason) }
        func quoted(_ text: String) -> String { "« " + (text.count > 60 ? String(text.prefix(60)) + "…" : text) + " »" }
        let ids = Set(segments.map(\.id))
        guard !result.overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw fail("résumé vide") }
        guard result.overview.count <= 20_000 else { throw fail("résumé trop long") }
        try validateQuality(result, segments: segments)
        guard (result.key_points ?? []).count <= 4 else { throw fail("plus de quatre points essentiels") }
        guard (result.details ?? []).count <= maximumDetails else { throw fail("plus de \(maximumDetails) thèmes") }
        for topic in (result.key_points ?? []) + (result.details ?? []) {
            guard !topic.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, topic.title.count <= 160 else { throw fail("titre de thème vide ou trop long " + quoted(topic.title)) }
            guard !topic.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, topic.text.count <= 2200 else { throw fail("paragraphe vide ou de plus de 2 200 caractères pour " + quoted(topic.title)) }
            guard (1...maximumEvidenceReferences).contains(topic.evidence_segment_ids.count) else { throw fail("\(topic.evidence_segment_ids.count) références pour " + quoted(topic.title) + ", 1 à \(maximumEvidenceReferences) attendues") }
            guard Set(topic.evidence_segment_ids).isSubset(of: ids) else { throw fail("référence hors des passages fournis pour " + quoted(topic.title)) }
        }
        for decision in result.decisions {
            guard !decision.text.isEmpty, !decision.evidence_segment_ids.isEmpty else { throw fail("décision vide ou sans référence") }
            guard Set(decision.evidence_segment_ids).isSubset(of: ids) else { throw fail("référence hors des passages fournis pour la décision " + quoted(decision.text)) }
        }
        for action in result.action_items {
            guard !action.text.isEmpty, action.assignee_person_id == nil, !action.evidence_segment_ids.isEmpty else { throw fail("action vide ou sans référence") }
            guard Set(action.evidence_segment_ids).isSubset(of: ids) else { throw fail("référence hors des passages fournis pour l’action " + quoted(action.text)) }
            if let name = action.assignee_name {
                let candidates = speakers.filter { $0.label == name }
                let evidence = segments.filter { action.evidence_segment_ids.contains($0.id) }
                guard !candidates.isEmpty else { throw fail("action " + quoted(action.text) + " attribuée à « \(name) », qui n’est pas une voix de la session") }
                guard evidence.contains(where: { segment in candidates.contains(where: { $0.id == segment.speakerID }) || segment.text.contains(name) }) else {
                    throw fail("action " + quoted(action.text) + " attribuée à \(name) sans passage cité où \(name) parle ou est nommé")
                }
            }
            if let date = action.due_date {
                guard date.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil,
                      segments.filter({ action.evidence_segment_ids.contains($0.id) }).contains(where: { $0.text.contains(date) }) else { throw fail("échéance \(date) absente des passages cités pour " + quoted(action.text)) }
            }
        }
    }
}

private struct SummaryInputFingerprint: Encodable {
    let title: String
    let notes: String
    /// Absent when the session has no timed note, so earlier hashes are unchanged.
    let noteEntries: [NoteEntry]?
    let segments: [TranscriptSegment]
    let speakers: [Speaker]
    /// Absent, as in earlier versions, for a session never resumed: its hash is unchanged.
    let boundaries: [CaptureBoundary]?
}

extension SummaryContent {
    mutating func retainEvidence(in ids: Set<UUID>) {
        for i in decisions.indices { decisions[i].evidence_segment_ids.removeAll { !ids.contains($0) } }
        for i in action_items.indices { action_items[i].evidence_segment_ids.removeAll { !ids.contains($0) } }
        for i in (key_points ?? []).indices { key_points?[i].evidence_segment_ids.removeAll { !ids.contains($0) } }
        for i in (details ?? []).indices { details?[i].evidence_segment_ids.removeAll { !ids.contains($0) } }
        recordingConsentSegmentIDs?.removeAll { !ids.contains($0) }
    }
}
