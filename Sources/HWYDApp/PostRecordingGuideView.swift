import SwiftUI
import HWYDCore

/// Under the player once a recording ends: what the Mac is doing on the session, the steps left,
/// and the one action that fits. Gone as soon as nothing is left to follow; a failure stays until
/// the transcription runs again.
struct PostRecordingGuideView: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    let guide: PostRecordingGuide
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                icon
                Text(title).font(.system(size: Studio.Size.body, weight: .semibold)).foregroundStyle(Studio.text)
                if let detail { Text(detail).font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted).lineLimit(1).truncationMode(.middle) }
                Spacer(minLength: 8)
                actions
            }.frame(minHeight: 24)
            PostRecordingSteps(items: guide.items, voiceCount: guide.voiceCount, noSpeech: guide.headline == .noSpeech)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(guide.failed ? Studio.copper.opacity(0.45) : Studio.line))
        .accessibilityElement(children: .contain).accessibilityLabel("Traitement de la session")
    }
    @ViewBuilder private var icon: some View {
        switch guide.headline {
        case .processing, .summarizing, .voiceWork: ProgressView().controlSize(.small).frame(width: 14, height: 14)
        case .waiting: Image(systemName: "clock").foregroundStyle(Studio.muted)
        case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(Studio.copper)
        case .noSpeech: Image(systemName: "mic").foregroundStyle(Studio.muted)
        case .cancelled: EmptyView()
        case .voicesToName, .summaryUpcoming, .transcriptReady: Image(systemName: "checkmark").foregroundStyle(Studio.mint)
        }
    }
    private var title: String {
        switch guide.headline {
        case .waiting: String(localized: "En attente")
        case .processing(.cleanup, _): String(localized: "Nettoyage du son en cours")
        case .processing(.transcription, _): String(localized: "Transcription en cours")
        case .processing(.voices, _): String(localized: "Séparation des voix en cours")
        case .voicesToName, .summaryUpcoming, .transcriptReady: String(localized: "Transcript prêt")
        case .summarizing: String(localized: "Rédaction de la synthèse")
        case .voiceWork(let work): Self.title(of: work)
        case .noSpeech: String(localized: "Aucune parole détectée.")
        case .failed: String(localized: "Le traitement s’est arrêté.")
        case .cancelled: String(localized: "Traitement annulé.")
        }
    }
    private var detail: String? {
        switch guide.headline {
        case .waiting(let behind?, _): String(localized: "· le Mac termine d’abord « \(behind) »")
        case .waiting(nil, _): String(localized: "· un autre traitement passe d’abord")
        case .processing(.transcription, let fraction?): "· " + fraction.formatted(.percent.precision(.fractionLength(0)))
        case .voicesToName(let count): String(localized: "· la synthèse démarrera une fois les \(count) voix nommées")
        case .summaryUpcoming: String(localized: "· la synthèse va démarrer")
        case .noSpeech: String(localized: "L’enregistrement et vos notes sont conservés.")
        case .failed: String(localized: "L’enregistrement est intact.")
        case .cancelled: String(localized: "L’enregistrement est conservé.")
        default: nil
        }
    }
    /// What the Mac does with the voices, said the same under the player and beside « Voix ».
    static func title(of work: PostRecordingGuide.VoiceWork) -> String {
        switch work {
        case .memorizing(let person?, 1): String(localized: "Mémorisation de la voix de \(person)")
        case .memorizing(_, let count) where count > 1: String(localized: "Mémorisation de \(count) voix")
        case .memorizing: String(localized: "Mémorisation de la voix")
        case .recognizing: String(localized: "Reconnaissance des voix")
        }
    }
    @ViewBuilder private var actions: some View {
        HStack(spacing: 6) {
            switch guide.headline {
            case .waiting(_, let sessionID):
                if let sessionID, sessionID != recording.id {
                    Button("Voir") { model.navigate(to: .session(sessionID, .notes)) }.buttonStyle(StudioButtonStyle(compact: true))
                }
                Button("Annuler") { model.cancelTranscription(recording.id) }.buttonStyle(StudioButtonStyle(compact: true))
            case .processing:
                Button("Annuler") { model.cancelTranscription(recording.id) }.buttonStyle(StudioButtonStyle(compact: true))
            case .summarizing:
                Button("Annuler") { model.cancelSummary(of: recording.id) }.buttonStyle(StudioButtonStyle(compact: true))
            case .transcriptReady(canSummarize: true):
                Button("Générer la synthèse") { model.generateSummary(recording.id); model.activeTab = .summary }.buttonStyle(StudioButtonStyle(compact: true))
            case .noSpeech:
                Button("Écouter") { model.togglePlayback() }.buttonStyle(StudioButtonStyle(compact: true))
            case .failed(let detail):
                if let detail { HelpButton(text: detail) }
                Button("Réessayer") { model.transcribe(recording.id) }.buttonStyle(StudioButtonStyle(primary: true, compact: true))
                    .disabled(recording.audioChunks.isEmpty)
            case .cancelled:
                Button("Reprendre le traitement") { model.transcribe(recording.id) }.buttonStyle(StudioButtonStyle(compact: true))
                    .disabled(recording.audioChunks.isEmpty)
            case .voicesToName, .summaryUpcoming, .transcriptReady, .voiceWork: EmptyView()
            }
        }
    }
}

/// The steps as labelled segments; the transcription, the long one, is three times as wide.
private struct PostRecordingSteps: View {
    let items: [PostRecordingGuide.Item]
    let voiceCount: Int
    let noSpeech: Bool
    var body: some View {
        let weights = items.map { $0.step == .transcription ? 3.0 : 1.0 }
        let total = weights.reduce(0, +), gap = 6.0
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - gap * Double(max(0, items.count - 1)))
            HStack(alignment: .top, spacing: gap) {
                ForEach(Array(items.enumerated()), id: \.element.step) { index, item in
                    segment(item).frame(width: width * weights[index] / total, alignment: .leading)
                }
            }
        }.frame(height: 22)
    }
    private func segment(_ item: PostRecordingGuide.Item) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { bar in
                ZStack(alignment: .leading) {
                    Capsule().fill(Studio.line)
                    switch item.state {
                    case .done: Capsule().fill(Studio.mint)
                    case .current(let fraction?): Capsule().fill(Studio.mint).frame(width: bar.size.width * fraction)
                    case .current(nil): ProcessingSweep(width: bar.size.width)
                    case .failed: Capsule().fill(Studio.copper).frame(width: bar.size.width * 0.6)
                    case .pending: EmptyView()
                    }
                }
            }.frame(height: 3)
            HStack(spacing: 4) {
                if item.state == .done { Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)) }
                Text(caption(item)).lineLimit(1).truncationMode(.tail)
            }.font(.system(size: Studio.Size.caption)).foregroundStyle(color(item.state))
        }.accessibilityElement(children: .combine)
    }
    private func color(_ state: PostRecordingGuide.StepState) -> Color {
        switch state {
        case .done: Studio.muted
        case .current: Studio.text
        case .failed: Studio.copper
        case .pending: Studio.muted.opacity(0.6)
        }
    }
    private func caption(_ item: PostRecordingGuide.Item) -> String {
        switch (item.step, item.state) {
        case (.cleanup, .done): String(localized: "Son nettoyé")
        case (.cleanup, .failed): String(localized: "Nettoyage interrompu")
        case (.cleanup, _): String(localized: "Nettoyage du son")
        case (.transcription, .done): noSpeech ? String(localized: "Rien à transcrire") : String(localized: "Transcript prêt")
        case (.transcription, .current(let fraction?)): String(localized: "Transcription") + " · " + fraction.formatted(.percent.precision(.fractionLength(0)))
        case (.transcription, .failed): String(localized: "Transcription interrompue")
        case (.transcription, _): String(localized: "Transcription")
        case (.voices, .done): voiceCount > 0 ? String(localized: "\(voiceCount) voix") : String(localized: "Voix séparées")
        case (.voices, .failed): String(localized: "Séparation interrompue")
        case (.voices, _): String(localized: "Voix")
        case (.summary, _): String(localized: "Synthèse")
        }
    }
}

/// A step running with no measure: a short mint mark that sweeps across the bar, left to right.
/// It stands still in the middle with Reduce Motion on, and in snapshots.
private struct ProcessingSweep: View {
    let width: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var still: Bool {
        if case .snapshot = AppRoot.mode { return true }
        return reduceMotion
    }
    var body: some View {
        let mark = width * 0.3
        TimelineView(.animation(minimumInterval: 1 / 60, paused: still)) { timeline in
            let period = 1.6
            let t = still ? 0.5 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            // Ease in and out, so the mark slows at both ends instead of jumping back.
            let eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
            Capsule().fill(Studio.mint.opacity(0.8)).frame(width: mark)
                .offset(x: -mark + (width + mark) * eased)
        }
        .frame(width: width, alignment: .leading)
        .clipShape(Capsule())
    }
}

/// The sidebar mark of a session, in a fixed 14 pt spot after its title.
struct SessionMarkView: View {
    let mark: SessionMark?
    var body: some View {
        Group {
            switch mark {
            case .working(let fraction?):
                ZStack {
                    Circle().stroke(Studio.line, lineWidth: 1.5)
                    Circle().trim(from: 0, to: fraction).stroke(Studio.mint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round)).rotationEffect(.degrees(-90))
                }.frame(width: 10, height: 10)
            case .working(nil): ProgressView().controlSize(.mini).scaleEffect(0.7)
            case .waiting: Circle().stroke(Studio.muted, style: StrokeStyle(lineWidth: 1.2, dash: [1.5, 2])).frame(width: 10, height: 10)
            case .voicesToName: Circle().fill(Studio.copper).frame(width: 6, height: 6)
            case .failed: Image(systemName: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(Studio.copper)
            case nil: EmptyView()
            }
        }
        .frame(width: 14, height: 14)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityHidden(mark == nil)
    }
    private var help: String {
        switch mark {
        case .working(let fraction?): String(localized: "Transcription") + " · " + fraction.formatted(.percent.precision(.fractionLength(0)))
        case .working(nil): String(localized: "Traitement en cours")
        case .waiting: String(localized: "En attente")
        case .voicesToName(let count): String(localized: "\(count) voix à nommer")
        case .failed: String(localized: "Traitement interrompu")
        case nil: ""
        }
    }
}
