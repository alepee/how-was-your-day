import SwiftUI
import HWYDCore

/// The calendars HWYD follows: access, which calendars, and the words that leave an event out.
struct CalendarSourcesView: View {
    @ObservedObject var calendar: CalendarIntegration
    @FocusState private var exclusionsFocused: Bool
    /// Exclusions as last applied, so leaving the field only saves a real change.
    @State private var appliedExclusions: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(calendar.status).font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(calendar.busy ? "Connexion…" : "Autoriser les calendriers") { Task { await calendar.connect() } }.disabled(calendar.busy)
                Button("Actualiser") { Task { await calendar.refresh() } }
            }.buttonStyle(StudioButtonStyle(compact: true))
            if calendar.enabled {
                Toggle("Suivre les calendriers sélectionnés", isOn: Binding(get: { calendar.enabled }, set: { calendar.enabled = $0; calendar.saveSettings() }))
                ForEach(calendar.calendars) { item in
                    Toggle("\(item.title) · \(item.account)", isOn: Binding(get: { calendar.selectedCalendars.contains(item.id) }, set: { enabled in
                        if enabled { calendar.selectedCalendars.insert(item.id) } else { calendar.selectedCalendars.remove(item.id) }
                        calendar.saveSettings()
                    })).font(.system(size: Studio.Size.caption))
                }
                HStack(spacing: 6) {
                    TextField("Mots-clés exclus, séparés par des virgules", text: $calendar.excludedKeywords)
                        .textFieldStyle(.roundedBorder).focused($exclusionsFocused).onSubmit { applyExclusions() }
                    HelpButton(text: String(localized: "Exclusions sur le titre, appliquées en quittant le champ. Journées entières, événements annulés et invitations refusées sont ignorés."))
                }
            }
        }.padding(.bottom, 8)
            .onAppear { appliedExclusions = calendar.excludedKeywords }
            .onChange(of: exclusionsFocused) { _, focused in if !focused { applyExclusions() } }
    }
    private func applyExclusions() {
        guard calendar.excludedKeywords != appliedExclusions else { return }
        appliedExclusions = calendar.excludedKeywords
        calendar.saveSettings()
    }
}

/// Meeting reminders: on or off, how long before, and a test. They need the calendars.
struct CalendarRemindersView: View {
    @ObservedObject var calendar: CalendarIntegration
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line(String(localized: "Me rappeler les réunions"), help: String(localized: "« Rejoindre et enregistrer » ouvre la visio et lance la capture ; « Enregistrer sans rejoindre » lance seulement la capture. Sans clic, aucun enregistrement. Les rappels s’affichent seulement quand HWYD est ouvert.")) {
                Toggle("Me rappeler les réunions", isOn: Binding(get: { calendar.reminders }, set: { value in
                    if value { calendar.enableReminders() } else { calendar.reminders = false; calendar.saveSettings() }
                })).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Studio.mint).disabled(calendar.busy || !calendar.enabled)
            }
            line(String(localized: "Avant la réunion")) {
                Picker("Avant la réunion", selection: Binding(get: { calendar.leadMinutes }, set: { calendar.leadMinutes = $0; calendar.saveSettings() })) {
                    Text("Au début").tag(0)
                    ForEach([1, 5, 10, 15], id: \.self) { Text("\($0) min").tag($0) }
                }.labelsHidden().frame(width: 140)
            }.disabled(!calendar.reminders).opacity(calendar.reminders ? 1 : 0.5)
            line(String(localized: "Rappel de test")) {
                Button("Afficher") { calendar.sendTestReminder() }.buttonStyle(StudioButtonStyle(compact: true))
            }.disabled(!calendar.reminders).opacity(calendar.reminders ? 1 : 0.5)
            if calendar.testReminderFailed {
                Text("Notifications refusées : autorisez HWYD dans Réglages Système › Notifications, ou choisissez l’alerte flottante.")
                    .font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.copper).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
            }
            if !calendar.enabled {
                Text("Autorisez d’abord les calendriers.").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).padding(.bottom, 8)
            }
        }
    }
    private func line<Control: View>(_ title: String, help: String? = nil, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: Studio.Size.body))
            if let help { HelpButton(text: help) }
            Spacer(minLength: 12)
            control()
        }.frame(minHeight: 26).padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(Studio.line.opacity(0.55)).frame(height: 0.5) }
    }
}
struct UpcomingMeetingsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var calendar: CalendarIntegration
    var body: some View {
        if calendar.enabled {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: String(localized: "À venir"))
                if calendar.upcoming.isEmpty { Text(calendar.status).font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted) }
                ForEach(Array(calendar.upcoming.prefix(4))) { event in
                    HStack(spacing: 14) {
                        Image(systemName: "calendar").foregroundStyle(Studio.mint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(event.title).font(.system(size: Studio.Size.body, weight: .medium)).lineLimit(2)
                            Text("\(event.start.formatted(date: .abbreviated, time: .shortened)) · \(event.calendarTitle)").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                        }
                        Spacer()
                        Group {
                            if event.meetingURL != nil {
                                Button(String(localized: "calendar.record", defaultValue: "Enregistrer", comment: "Records an upcoming meeting without joining it")) { calendar.activate(event.id, join: false) }
                                    .buttonStyle(StudioButtonStyle()).help("Lance la capture sans ouvrir la visio")
                                Button("Rejoindre et enregistrer") { calendar.activate(event.id, join: true) }
                                    .buttonStyle(StudioButtonStyle(primary: true)).help("Ouvre la visio et lance la capture")
                            } else {
                                Button(String(localized: "calendar.record", defaultValue: "Enregistrer", comment: "Records an upcoming meeting without joining it")) { calendar.activate(event.id, join: false) }.buttonStyle(StudioButtonStyle())
                            }
                        }.disabled(model.activeCaptureID != nil || model.isStarting)
                    }.padding(14).background(Studio.surface, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }
}
