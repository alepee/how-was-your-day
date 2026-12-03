import SwiftUI
import HWYDCore

struct CaptureView: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    var compact = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    if model.isCapturePaused {
                        Image(systemName: "pause.fill").font(.system(size: 8)).foregroundStyle(Studio.muted)
                        Text("En pause · rien n’est enregistré").font(.system(size: Studio.Size.body, weight: .medium)).foregroundStyle(Studio.muted)
                    } else {
                        Circle().fill(Studio.copper).frame(width: 7, height: 7)
                        // The demo is named here because the detached notepad has no banner.
                        Text(model.isDemoMode ? "Simulation" : "Enregistrement").font(.system(size: Studio.Size.body, weight: .medium)).foregroundStyle(Studio.copper)
                    }
                    Spacer()
                }
                TextField("Titre de la session", text: Binding(get: { model.activeCapture?.title ?? recording.title }, set: { value in model.update(recording.id) { $0.title = value } }))
                    .textFieldStyle(.plain).font(.system(size: compact ? Studio.Size.heading : Studio.Size.title, weight: .medium)).accessibilityLabel("Titre de la session en cours")
                HStack(spacing: 16) {
                    Picker("Type", selection: Binding(get: { model.activeCapture?.kind ?? .exchange }, set: { value in model.update(recording.id) { $0.kind = value } })) {
                        ForEach(SessionKind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.labelsHidden().frame(width: 150)
                    Spacer(minLength: 8)
                    Toggle(isOn: Binding(get: { model.activeCapture?.consentAnnounced ?? false }, set: { value in model.update(recording.id) { $0.consentAnnounced = value; $0.consentAnnouncedAt = value ? Date() : nil } })) {
                        Text("J’ai informé les personnes présentes").font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted)
                    }.toggleStyle(.checkbox)
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(timeLabel(model.elapsed, hours: true)).font(.system(size: compact ? 38 : 52, weight: .light, design: .monospaced)).tracking(-2)
                        .opacity(model.isCapturePaused ? 0.45 : 1)
                    Spacer()
                    if !compact { Button { model.openNotepad?() } label: { Label("Détacher les notes", systemImage: "macwindow.on.rectangle") }.buttonStyle(StudioButtonStyle()) }
                }
                if let prompt = model.inactivityPrompt { InactivityCallout(prompt: prompt) }
                if let offer = model.microphoneOffer { MicrophoneOfferCallout(offer: offer) }
                microphoneRow
                if !compact {
                    HStack(spacing: 12) {
                        source(String(localized: "Micro"), symbol: "mic", level: model.micLevel)
                        source(String(localized: "Système"), symbol: "speaker.wave.2", level: model.systemLevel)
                    }
                }
                Divider().overlay(Studio.line)
                HStack(spacing: 10) {
                    Text("Notes").font(.system(size: Studio.Size.heading, weight: .medium))
                    NotesSaveStatus()
                    Spacer()
                    Button { if !model.pasteNoteImage() { model.notifier.notify(.info(String(localized: "Aucune image dans le presse-papiers."))) } } label: { Label("Image", systemImage: "photo.badge.plus") }
                        .buttonStyle(StudioButtonStyle(compact: true)).help("Ajoute l’image du presse-papiers aux notes, à l’instant présent. ⌘V fonctionne aussi, comme le glisser-déposer.")
                    Button { model.addTimestamp() } label: { Label("Horodatage", systemImage: "plus") }.buttonStyle(StudioButtonStyle(compact: true)).keyboardShortcut("t", modifiers: [.command, .shift])
                }
                NotesEditor(recording: recording, headings: false)
                    .dropDestination(for: Data.self) { items, _ in
                        let images = items.filter { NSImage(data: $0) != nil }
                        images.forEach(model.addNoteImage)
                        return !images.isEmpty
                    }
            }.padding(compact ? 23 : 32)
        }.background(Studio.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Spacer()
                Button { model.toggleCapturePause() } label: {
                    Label(model.isCapturePaused ? "Reprendre" : "Pause", systemImage: model.isCapturePaused ? "record.circle" : "pause.fill")
                }.buttonStyle(StudioButtonStyle(primary: model.isCapturePaused)).keyboardShortcut("p", modifiers: [.command, .shift])
                    .help(model.isCapturePaused ? "Reprendre l’enregistrement dans la même session" : "Suspendre l’enregistrement sans terminer la session. Micro et audio système sont coupés pendant la pause.")
                Button { model.stopCapture() } label: { Label("Terminer la session", systemImage: "stop.fill") }.buttonStyle(StudioButtonStyle(primary: true, destructive: true))
            }.padding(.horizontal, compact ? 23 : 32).padding(.vertical, 15).background(Studio.inset).overlay(alignment: .top) { Rectangle().fill(Studio.line).frame(height: 1) }
        }
    }
    /// The microphone recorded, which the user can change at any time.
    @ViewBuilder private var microphoneRow: some View {
        if !model.captureMicrophones.devices.isEmpty || model.captureMicrophone != nil {
            HStack(spacing: 8) {
                Image(systemName: "mic").foregroundStyle(Studio.muted)
                Text("Micro").font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted)
                MicrophonePicker(devices: devices, selection: model.captureMicrophone?.uid, disabled: model.isSwitchingMicrophone) { model.chooseMicrophone($0) }
                    .accessibilityLabel("Micro enregistré")
                if model.isSwitchingMicrophone { ProgressView().controlSize(.small) }
                Spacer()
            }
        }
    }
    /// The inputs present, with the one recorded even while the list is being read again.
    private var devices: [MicrophoneDevice] {
        let list = model.captureMicrophones.devices
        guard let current = model.captureMicrophone, !list.contains(where: { $0.uid == current.uid }) else { return list }
        return [current] + list
    }
    private func source(_ name: String, symbol: String, level: Float) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(name, systemImage: symbol).font(.system(size: Studio.Size.caption, weight: .medium))
            WaveformView(level: level).frame(height: 45)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Studio.surface, in: RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Studio.line))
    }
}
/// The microphone the system proposed while recording, until the user answers. Not answering
/// keeps the microphone in use.
struct MicrophoneOfferCallout: View {
    @EnvironmentObject var model: AppModel
    let offer: MicrophoneOffer
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: offer.device.transport == .bluetooth ? "headphones" : "mic.badge.plus").foregroundStyle(Studio.copper).frame(width: 18)
            VStack(alignment: .leading, spacing: 8) {
                Text("Nouveau micro disponible : \(offer.device.name)").font(.system(size: Studio.Size.body, weight: .semibold))
                Text(MicrophoneText.offer(offer)).font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Basculer") { model.acceptMicrophoneOffer() }.buttonStyle(StudioButtonStyle(primary: true, compact: true))
                    Button(offer.current.map { String(localized: "Garder \($0)") } ?? String(localized: "Garder le micro actuel")) { model.declineMicrophoneOffer() }
                        .buttonStyle(StudioButtonStyle(compact: true))
                }.disabled(model.isSwitchingMicrophone)
            }
            Spacer(minLength: 0)
        }
        .padding(14).background(Studio.surface, in: RoundedRectangle(cornerRadius: 7))
        .overlay(alignment: .leading) { UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 7).fill(Studio.copper).frame(width: 3) }
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Studio.line))
        .accessibilityElement(children: .contain)
    }
}
/// « Vous avez fini ? »: nobody spoke for a while. The countdown runs until the capture stops on
/// its own; speech or an answer withdraws it.
struct InactivityCallout: View {
    @EnvironmentObject var model: AppModel
    let prompt: InactivityPrompt
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "waveform.slash").foregroundStyle(Studio.copper).frame(width: 18)
            VStack(alignment: .leading, spacing: 8) {
                Text("Vous avez fini ?").font(.system(size: Studio.Size.body, weight: .semibold))
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, prompt.stopsAt.timeIntervalSince(context.date))
                    Text("Personne n’a parlé depuis \(InactivityText.minutes(prompt.silence)) min. Arrêt dans \(timeLabel(left, hours: false)).")
                        .font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button("Pas encore") { model.keepRecording() }.buttonStyle(StudioButtonStyle(primary: true, compact: true))
                    Button("Arrêter") { model.stopCapture() }.buttonStyle(StudioButtonStyle(destructive: true, compact: true))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14).background(Studio.surface, in: RoundedRectangle(cornerRadius: 7))
        .overlay(alignment: .leading) { UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 7).fill(Studio.copper).frame(width: 3) }
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Studio.line))
        .accessibilityElement(children: .contain)
    }
}
/// « Qui parle ici ? »: one list to say who a voice is. Another voice of the session regroups it;
/// a known or new person names it, and naming retains the voice in the person's print unless
/// the user picks « Nommer sans retenir ». Ignoring stays visible at the bottom.
struct SpeakerEditor: View {
    @EnvironmentObject var model: AppModel
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    /// The row Return or the primary button acts on.
    @State private var highlighted: Row?
    enum Row: Hashable { case voice(UUID), person(UUID), new }
    private var speaker: Speaker? { model.selected?.speakers.first { $0.id == model.editingSpeakerID } }
    private var voice: VoiceOverview? { model.selected?.voiceOverview.first { $0.id == model.editingSpeakerID } }
    private var speech: Double { voice?.speechDuration ?? 0 }
    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var editable: Bool { !model.voiceEditingLocked }
    /// The other voices of the session this one can join. An unnamed voice of the other track
    /// stays out: the tracks are aligned only once one of them is named.
    private var sessionVoices: [Speaker] {
        guard let speaker, let recording = model.selected, editable else { return [] }
        return recording.speakers.filter { other in
            other.id != speaker.id && !other.ignored && (other.source == speaker.source || other.confirmed || speaker.confirmed)
                && PeopleSearch.name(other.label, matches: name)
        }
    }
    private var people: [VoicePerson] { PeopleSearch.matches(name, in: model.people) }
    /// A typed name that is no one known yet gets its own row, last.
    private var offersNewName: Bool { !typed.isEmpty && PeopleSearch.exact(typed, in: model.people) == nil }
    private var rows: [Row] { sessionVoices.map { .voice($0.id) } + people.map { .person($0.id) } + (offersNewName ? [.new] : []) }
    private var chosenPerson: VoicePerson? {
        guard case .person(let id) = highlighted else { return nil }
        return model.people.first { $0.id == id }
    }
    private var chosenVoice: Speaker? {
        guard case .voice(let id) = highlighted else { return nil }
        return model.selected?.speakers.first { $0.id == id }
    }
    private var chosenName: String { chosenPerson?.name ?? (highlighted == .new ? typed : "") }
    /// Why naming cannot retain the voice, when the user should know.
    private var notRetained: String? {
        if let person = chosenPerson, person.opposed { return String(localized: "\(person.name) est exclue de la reconnaissance : sa voix ne sera pas retenue.") }
        if speech < 20 { return String(localized: "\(speechLabel(speech)) de parole : trop peu pour retenir cette voix.") }
        return nil
    }
    /// Naming retains the voice: not for an opposed person, a voice too short, a voice already in
    /// this person's print, or a demonstration.
    private var retains: Bool {
        guard !chosenName.isEmpty, notRetained == nil, !model.isDemoMode, model.selected?.isDemo != true, editable else { return false }
        if let speaker, let person = chosenPerson, speaker.memorized, speaker.personID == person.id { return false }
        return true
    }
    private func updateName(_ value: String) {
        guard name != value else { return }
        name = value
        highlighted = typed.isEmpty ? nil : PeopleSearch.exact(typed, in: model.people).map { .person($0.id) } ?? rows.first
    }
    private func primary() {
        if let other = chosenVoice, let speaker {
            model.editingSpeakerID = nil
            model.mergeSpeaker(speaker.id, into: other.id)
        } else if retains, let speaker {
            model.rememberSpeaker(name: chosenName, speakerID: speaker.id, personID: chosenPerson?.id)
        } else {
            nameOnly()
        }
    }
    private func nameOnly() {
        guard !chosenName.isEmpty else { return }
        model.speakerName = chosenName
        model.confirmSpeaker(personID: chosenPerson?.id)
    }
    private func move(_ step: Int) {
        let rows = rows
        guard !rows.isEmpty else { return }
        let current = highlighted.flatMap { rows.firstIndex(of: $0) } ?? (step > 0 ? -1 : rows.count)
        highlighted = rows[min(max(current + step, 0), rows.count - 1)]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let speaker, let recording = model.selected, editable {
                ForEach(recording.separableVoices(of: speaker.id)) { other in
                    HStack(spacing: 8) {
                        Image(systemName: "person.2").foregroundStyle(Studio.copper)
                        Text(other.automatic == .merged ? "Regroupe aussi \(other.label), automatiquement" : "Regroupe aussi \(other.label)")
                            .font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.copper)
                        Spacer(minLength: 8)
                        Button("Séparer") {
                            model.editingSpeakerID = nil
                            model.separateSpeaker(other.id, from: speaker.id)
                        }.buttonStyle(StudioButtonStyle(compact: true))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Studio.copper.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    TextField("Rechercher ou saisir un nom", text: Binding(get: { name }, set: updateName)).textFieldStyle(.roundedBorder)
                        .focused($nameFocused)
                        .onSubmit { primary() }
                        .onKeyPress(.downArrow) { move(1); return .handled }
                        .onKeyPress(.upArrow) { move(-1); return .handled }
                        .accessibilityHint("Les flèches parcourent la liste.")
                    if !name.isEmpty {
                        Button { updateName(""); nameFocused = true } label: {
                            Label("Effacer", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                        }.buttonStyle(.plain).foregroundStyle(Studio.muted).help("Effacer")
                    }
                }
                list
            }
            if chosenVoice == nil, !chosenName.isEmpty, let notRetained {
                Text(notRetained).font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
            }
            footer
        }.padding(24).frame(width: 520).background(Studio.background).foregroundStyle(Studio.text).preferredColorScheme(model.appearancePreference.colorScheme)
            .onAppear {
                let linked = speaker?.personID ?? speaker?.proposedIdentity?.personID
                if let person = model.people.first(where: { $0.id == linked }) ?? PeopleSearch.exact(model.speakerName, in: model.people) {
                    highlighted = .person(person.id)
                } else {
                    updateName(model.speakerName)
                }
                nameFocused = true
            }
    }
    private var header: some View {
        let playing = speaker != nil && model.playback.voiceID == speaker?.id
        let canPlay = model.selected?.audioChunks.isEmpty == false && voice?.spans.isEmpty == false
        return HStack(spacing: 12) {
            Button { if let speaker { model.toggleVoicePlayback(speaker.id) } } label: {
                Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 11))
                    .foregroundStyle(playing ? Studio.onAccent : Studio.copper)
                    .frame(width: 32, height: 32).background(playing ? Studio.mint : Studio.copper.opacity(0.12), in: Circle())
            }.buttonStyle(.plain).disabled(!canPlay)
                .help(canPlay ? (playing ? "Arrêter l’écoute" : "Écouter les passages de cette voix") : "Aucun audio pour cette voix")
                .accessibilityLabel(playing ? "Arrêter l’écoute" : "Écouter les passages de cette voix")
            VStack(alignment: .leading, spacing: 2) {
                Text("Qui parle ici ?").font(.system(size: Studio.Size.heading, weight: .medium))
                if let speaker {
                    Text("\(speaker.label) · \(speechLabel(speech)) de parole").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                }
            }
        }
    }
    private var list: some View {
        let voices = sessionVoices, people = people
        let sections = !voices.isEmpty && !people.isEmpty
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if sections { sectionTitle("Dans cette session") }
                    ForEach(voices) { other in
                        PersonRow(title: other.label, detail: nil, symbol: "person.wave.2", highlighted: highlighted == .voice(other.id),
                                  select: { highlighted = .voice(other.id) }) { highlighted = .voice(other.id); primary() }
                            .id(Row.voice(other.id))
                    }
                    if sections { sectionTitle("Personnes connues") }
                    ForEach(people) { person in
                        PersonRow(title: person.name, detail: status(of: person), symbol: "person.crop.circle", highlighted: highlighted == .person(person.id),
                                  select: { highlighted = .person(person.id) }) { highlighted = .person(person.id); primary() }
                            .id(Row.person(person.id))
                    }
                    if offersNewName {
                        PersonRow(title: String(localized: "Nouvelle personne « \(typed) »"), detail: nil, symbol: "plus.circle", highlighted: highlighted == .new,
                                  select: { highlighted = .new }) { highlighted = .new; primary() }
                            .id(Row.new)
                    }
                    if rows.isEmpty {
                        Text("Saisissez le nom de la personne").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).padding(8)
                    }
                }.padding(4)
            }
            .frame(height: 210)
            .background(Studio.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Studio.line))
            .onChange(of: highlighted) { if let row = $1 { proxy.scrollTo(row) } }
        }
    }
    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.system(size: Studio.Size.caption, weight: .semibold)).foregroundStyle(Studio.muted).textCase(.uppercase)
            .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
    }
    private var footer: some View {
        HStack(spacing: 8) {
            if let speaker, editable {
                Button("Ignorer cette voix") {
                    model.editingSpeakerID = nil
                    model.setSpeakerIgnored(speaker.id, true)
                }.buttonStyle(StudioButtonStyle(destructive: true))
                    .help("Écho, bruit, musique : ses passages sont masqués du transcript. Rétablissable depuis sa tuile.")
            }
            Spacer()
            Button("Annuler") { model.editingSpeakerID = nil }.buttonStyle(StudioButtonStyle())
            if let other = chosenVoice {
                Button("Regrouper avec \(other.label)") { primary() }.buttonStyle(StudioButtonStyle(primary: true))
            } else if retains {
                NameSplitButton(name: primary, nameOnly: nameOnly)
            } else {
                Button("Nommer") { primary() }.buttonStyle(StudioButtonStyle(primary: true)).disabled(chosenName.isEmpty || !editable)
            }
        }
    }
    /// Only the recognition's proposal is marked: it helps choose. Whether a person is recognized or
    /// opposed recognition does not; the footer says what naming them does once they are chosen.
    private func status(of person: VoicePerson) -> PersonRow.Status? {
        person.id == speaker?.proposedIdentity?.personID ? .init(text: String(localized: "proposée"), color: Studio.copper) : nil
    }
}

/// « Nommer » retains the voice; the chevron offers to name without retaining it.
private struct NameSplitButton: View {
    let name: () -> Void
    let nameOnly: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            Button(action: name) {
                Text("Nommer").padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 10).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .help("Nomme la voix et la retient pour reconnaître la personne dans les prochaines sessions.")
            Rectangle().fill(Studio.onAccent.opacity(0.35)).frame(width: 1).padding(.vertical, 6)
            Menu {
                Button("Nommer sans retenir sa voix", action: nameOnly)
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .padding(.horizontal, 9).padding(.vertical, 10).contentShape(Rectangle())
                .fixedSize()
                .accessibilityLabel("Autres façons de nommer")
        }
        .font(.system(size: Studio.Size.body, weight: .medium))
        .foregroundStyle(Studio.onAccent)
        .background(Studio.mint, in: RoundedRectangle(cornerRadius: 7))
        .fixedSize()
    }
}

private struct PersonRow: View {
    struct Status { let text: String; let color: Color }
    let title: String
    let detail: Status?
    let symbol: String
    let highlighted: Bool
    let select: () -> Void
    let commit: () -> Void
    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: Studio.Size.body)).foregroundStyle(highlighted ? Studio.mint : Studio.muted)
                Text(title).font(.system(size: Studio.Size.body)).lineLimit(1)
                Spacer(minLength: 8)
                if let detail { Text(detail.text).font(.system(size: Studio.Size.caption)).foregroundStyle(detail.color).lineLimit(1) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
            .background(highlighted ? Studio.mint.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded(commit))
            .accessibilityAddTraits(highlighted ? .isSelected : [])
            .accessibilityAction(named: "Choisir", commit)
    }
}
