import SwiftUI
import HWYDCore

/// One tile per detected voice: listen to its passages, then name or regroup it once for the whole session.
struct VoiceTilesView: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    var body: some View {
        // Voices to name first, then the ones too brief to name, then the ignored ones: those are
        // done, like confirmed ones, but rarely revisited.
        let overview = recording.voiceOverview
        let voices = overview.filter { $0.state != .ignored && $0.state != .minor } + overview.filter { $0.state == .minor } + overview.filter { $0.state == .ignored }
        let proposals = recording.pendingSplitProposals
        let pending = voices.filter { $0.state == .unidentified || $0.state == .proposed }.count
        let playingID = model.playback.voiceID
        let locked = model.voiceEditingLocked
        let known = model.people.filter { !$0.opposed }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Eyebrow(text: voices.isEmpty ? String(localized: "Voix") : pending == 0 ? String(localized: "Voix · \(voices.count)") : String(localized: "Voix · \(pending) à nommer"))
                if !voices.isEmpty {
                    HelpButton(text: String(localized: "Cliquez une voix pour écouter ses passages. Glissez-la sur une autre pour la regrouper. Ouvrez la fiche de la voix pour changer son nom, la séparer ou l’ignorer. Rétablissez une voix ignorée ou trop brève depuis sa tuile."))
                }
                if let work = model.voiceWork(of: recording.id) {
                    // Said under the player when the guide is there; here otherwise.
                    if model.postRecordingGuide(for: recording)?.headline != .voiceWork(work) {
                        ProgressView().controlSize(.small).padding(.leading, 4)
                        Text(PostRecordingGuideView.title(of: work) + "…").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                    }
                } else if !model.queuedVoiceWork(of: recording.id).isEmpty {
                    Image(systemName: "clock").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).padding(.leading, 4)
                    Text("En attente…").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                        .help("Démarre à la fin du traitement en cours.")
                    Button("Annuler") { model.cancelQueuedVoiceWork(of: recording.id) }.buttonStyle(StudioButtonStyle(compact: true))
                }
                Spacer(minLength: 8)
                if !voices.isEmpty, model.people.contains(where: { $0.recognitionEnabled && !$0.channels.isEmpty }) {
                    Button("Reconnaître les voix") { model.identifyVoices() }.buttonStyle(StudioButtonStyle(compact: true))
                        .disabled(recording.isDemo || recording.audioErasedAt != nil || locked || model.work.isQueued(.voice(session: recording.id)))
                        .help("Compare les voix non confirmées de cette session aux personnes mémorisées. Chaque proposition reste à confirmer.")
                }
            }
            if !voices.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(voices) { voice in
                            VoiceTile(voice: voice, playing: playingID == voice.id, canPlay: recording.hasAudio && !voice.spans.isEmpty,
                                      locked: locked, others: recording.speakers.filter { $0.id != voice.id && !$0.ignored },
                                      proposed: voice.speaker.proposedIdentity.flatMap { match in known.first { $0.id == match.personID } },
                                      separable: recording.separableVoices(of: voice.id))
                        }
                    }.padding(.vertical, 1)
                }
            }
            ForEach(proposals) { proposal in
                SplitProposalRow(proposal: proposal, recording: recording, locked: locked, playing: playingID == proposal.id,
                                 target: proposal.mergeInto.flatMap { id in recording.speakers.first { $0.id == id && !$0.ignored } },
                                 person: proposal.proposedIdentity.flatMap { match in known.first { $0.id == match.personID } })
            }
        }
    }
}

private struct VoiceTile: View {
    @EnvironmentObject var model: AppModel
    let voice: VoiceOverview
    let playing: Bool
    let canPlay: Bool
    let locked: Bool
    let others: [Speaker]
    let proposed: VoicePerson?
    let separable: [Speaker]
    @State private var targeted = false
    private var accent: Color { voice.state == .confirmed ? Studio.mint : voice.state == .ignored || voice.state == .minor ? Studio.muted : Studio.copper }
    /// What sets this voice aside, after its track and speech time.
    private var aside: String? {
        switch voice.state {
        case .ignored: voice.speaker.automatic == .echo ? String(localized: "écho probable") : String(localized: "ignorée")
        case .minor: String(localized: "trop brève")
        default: separable.contains { $0.automatic == .merged } ? String(localized: "regroupée") : nil
        }
    }
    var body: some View {
        HStack(spacing: 0) {
            Button { model.toggleVoicePlayback(voice.id) } label: {
                HStack(spacing: 9) {
                    Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 9))
                        .foregroundStyle(playing ? Studio.onAccent : accent)
                        .frame(width: 24, height: 24).background(playing ? Studio.mint : accent.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(voice.speaker.label).font(.system(size: Studio.Size.body, weight: .medium)).lineLimit(1)
                        Text(verbatim: "\(sourceLabel(voice.speaker.source)) · \(speechLabel(voice.speechDuration))" + (aside.map { " · " + $0 } ?? "")).font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).lineLimit(1)
                    }
                }.padding(.leading, 10).padding(.trailing, 6).frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!canPlay)
                .help(canPlay ? (playing ? "Arrêter l’écoute" : "Écouter uniquement les passages de cette voix") : "Aucun audio pour cette voix")
                .accessibilityLabel(playing ? "Arrêter l’écoute de \(voice.speaker.label)" : "Écouter \(voice.speaker.label)")
            Divider().overlay(Studio.line).padding(.vertical, 8)
            if voice.state == .proposed, let proposed {
                // The same plain action as « Nommer » or « Modifier », plus a chevron to pick someone else.
                Button { model.confirmProposal(voice.id, as: proposed, speech: voice.speechDuration) } label: {
                    Text("Confirmer").font(.system(size: Studio.Size.caption, weight: .medium)).foregroundStyle(accent)
                        .padding(.leading, 10).padding(.trailing, 4)
                        .frame(maxHeight: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).fixedSize(horizontal: true, vertical: false)
                    .disabled(locked).help(stateHelp)
                    .accessibilityLabel("Confirmer \(proposed.name)")
                Menu {
                    Button("Une autre personne…") { model.beginSpeakerEdit(voice.speaker) }
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(accent)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .frame(width: 14).padding(.trailing, 8).frame(maxHeight: .infinity).contentShape(Rectangle())
                .disabled(locked)
                .accessibilityLabel("Une autre personne…")
            } else {
                Button(action: primaryAction) {
                    Text(actionTitle).font(.system(size: Studio.Size.caption, weight: .medium)).foregroundStyle(accent)
                        .padding(.horizontal, 10)
                        .frame(maxHeight: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).fixedSize(horizontal: true, vertical: false)
                    .disabled(locked).help(stateHelp)
            }
            if voice.state == .minor {
                Button { model.beginSpeakerEdit(voice.speaker) } label: {
                    Text("Modifier").font(.system(size: Studio.Size.caption, weight: .medium)).foregroundStyle(accent)
                        .padding(.trailing, 10)
                        .frame(maxHeight: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).fixedSize(horizontal: true, vertical: false)
                    .disabled(locked)
            }
        }
        .frame(height: 44)
        .opacity(voice.state == .ignored && !playing ? 0.6 : 1)
        .background(playing ? Studio.mint.opacity(0.1) : Studio.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(targeted ? Studio.mint : accent.opacity(voice.state == .confirmed ? 0.35 : 0.7),
                                                                style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: voice.state == .unidentified && !targeted ? [4, 3] : [])))
        .overlay(alignment: .topTrailing) { stateDot.padding(6) }
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .draggable(voice.id.uuidString) {
            Label(voice.speaker.label, systemImage: "person.wave.2").font(.system(size: Studio.Size.body, weight: .medium)).padding(8)
                .background(Studio.surface, in: RoundedRectangle(cornerRadius: 6))
        }
        .dropDestination(for: String.self) { items, _ in
            guard !locked, voice.state != .ignored, let first = items.first, let source = UUID(uuidString: first), source != voice.id,
                  others.contains(where: { $0.id == source }) else { return false }
            model.mergeSpeaker(source, into: voice.id)
            return true
        } isTargeted: { targeted = $0 && !locked && voice.state != .ignored }
    }
    private var stateDot: some View {
        Circle().fill(accent).frame(width: 6, height: 6)
            .opacity(voice.state == .unidentified ? 0.6 : 1)
            .accessibilityLabel(stateHelp)
    }
    private var actionTitle: String {
        switch voice.state {
        case .unidentified: String(localized: "Nommer")
        case .proposed: String(localized: "Nommer")
        case .confirmed: String(localized: "Modifier")
        case .ignored, .minor: String(localized: "Rétablir")
        }
    }
    private var stateHelp: String {
        switch voice.state {
        case .unidentified: String(localized: "Voix non identifiée")
        case .proposed: voice.speaker.proposedIdentity.map { String(localized: "Proposition à confirmer (score \($0.score.formatted(.number.precision(.fractionLength(2)))))") } ?? String(localized: "Proposition à confirmer")
        case .confirmed: String(localized: "Voix confirmée")
        case .ignored: voice.speaker.automatic == .echo
            ? String(localized: "Écho probable : cette voix du micro ne s’entend que pendant que l’appel parle. Passages masqués du transcript, de l’export et de la synthèse")
            : String(localized: "Voix ignorée : passages masqués du transcript, de l’export et de la synthèse")
        case .minor: String(localized: "Voix trop brève pour être nommée : ses passages restent dans le transcript sous « Autre voix »")
        }
    }
    private func primaryAction() {
        if voice.state == .ignored { model.setSpeakerIgnored(voice.id, false); return }
        if voice.state == .minor { model.restoreMinorVoice(voice.id); return }
        model.beginSpeakerEdit(voice.speaker)
    }
}

/// A voice the post-processing found to hold two people: listen to the part it would move, then answer.
private struct SplitProposalRow: View {
    @EnvironmentObject var model: AppModel
    let proposal: VoiceSplitProposal
    let recording: Recording
    let locked: Bool
    let playing: Bool
    let target: Speaker?
    let person: VoicePerson?
    var body: some View {
        let name = recording.speakers.first { $0.id == proposal.speakerID }?.label ?? String(localized: "Voix")
        let part = recording.splitParts(proposal.id)?.smaller ?? []
        let duration = speechLabel(part.reduce(0) { $0 + max(0, $1.end - $1.start) })
        HStack(spacing: 8) {
            Image(systemName: "person.2.wave.2").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.copper)
            Text(detail(name: name, duration: duration)).font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.copper)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(playing ? "Arrêter" : "Écouter ces passages") { model.toggleSplitPartPlayback(proposal.id) }
                .buttonStyle(StudioButtonStyle(compact: true)).disabled(!recording.hasAudio)
                .help("Écoute uniquement les passages qui seraient séparés de cette voix.")
            Button("Séparer") { model.acceptSplit(proposal.id) }.buttonStyle(StudioButtonStyle(compact: true)).disabled(locked)
                .help(target.map { String(localized: "Ces passages rejoignent \($0.label).") } ?? String(localized: "Ces passages deviennent une nouvelle voix. Annulable."))
            Button("Une seule personne") { model.dismissSplit(proposal.id) }.buttonStyle(StudioButtonStyle(compact: true)).disabled(locked)
                .help("Laisse la voix telle quelle et retire cette proposition.")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Studio.copper.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }
    private func detail(name: String, duration: String) -> String {
        if let target { return String(localized: "\(name) semble regrouper deux personnes : \(duration) ressemblent à \(target.label).") }
        if let person { return String(localized: "\(name) semble regrouper deux personnes : \(duration) ressemblent à \(person.name).") }
        return String(localized: "\(name) semble regrouper deux personnes : \(duration) viennent d’une autre voix.")
    }
}

func sourceLabel(_ source: AudioSource) -> String { source == .mic ? String(localized: "micro") : String(localized: "système") }
func speechLabel(_ seconds: Double) -> String {
    let value = Int(seconds.rounded())
    return value < 60 ? String(localized: "\(value) s") : String(localized: "\(value / 60) min \(String(format: "%02d", value % 60))")
}
