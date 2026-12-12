import SwiftUI
import Carbon.HIToolbox
import HWYDCore

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general = "Général", calendar = "Calendrier", audio = "Audio et voix", summary = "Synthèse", agents = "Accès des agents", data = "Données et agents" // l10n:ignore (identifiers, display uses title)
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .general: "circle.lefthalf.filled"
        case .calendar: "calendar"
        case .audio: "waveform"
        case .summary: "sparkles"
        case .agents: "person.badge.key"
        case .data: "internaldrive"
        }
    }
    /// Display name; `rawValue` stays the stable identifier.
    var title: String {
        switch self {
        case .general: String(localized: "Général")
        case .calendar: String(localized: "Réunions")
        case .audio: String(localized: "Audio et voix")
        case .summary: String(localized: "Synthèse")
        case .agents: String(localized: "Accès des agents")
        case .data: String(localized: "Données")
        }
    }
    var subtitle: String {
        switch self {
        case .general: String(localized: "Personnalisez votre espace de travail.")
        case .calendar: String(localized: "Calendriers, rappels, détection des appels et fin des enregistrements.")
        case .audio: String(localized: "Transcription, séparation des voix et personnes mémorisées sur ce Mac.")
        case .summary: String(localized: "Choisissez l’agent qui résume vos sessions, comme Claude ou Codex.")
        case .agents: String(localized: "Vos agents retrouvent vos sessions quand vous leur posez une question.")
        case .data: String(localized: "Retrouvez vos fichiers, choisissez combien de temps l’audio est gardé et publiez vos sessions.")
        }
    }
}

/// Settings apply as they change: there is no save button.
struct SettingsView: View {
    /// « Autre agent… » is chosen: the command field shows, even while its text names a known agent.
    @State private var customAgent = false
    @EnvironmentObject var model: AppModel
    /// Bindings to the summary settings; the model republishes their changes.
    private var summaryBindings: ObservedObject<SummarySettings>.Wrapper { ObservedObject(wrappedValue: model.summarySettings).projectedValue }
    @ObservedObject private var updater = AppRoot.updater
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 9) {
                    Eyebrow(text: String(localized: "Réglages"))
                    Text(model.settingsCategory.title).font(.system(size: Studio.Size.title, weight: .semibold))
                    Text(model.settingsCategory.subtitle).font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                Button { model.showSettings = false } label: { Label("Retour", systemImage: "arrow.left") }
                    .buttonStyle(StudioButtonStyle()).accessibilityLabel("Revenir à la session ou à la bibliothèque")
            }.padding(30)
            Rectangle().fill(Studio.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    content
                }.frame(maxWidth: 820, alignment: .leading).padding(30).frame(maxWidth: .infinity, alignment: .leading)
            }.id(model.settingsCategory)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: model.summarySettings.enabled) { _, _ in model.summarySettings.save() }
            .onChange(of: model.summarySettings.suggestTrim) { _, _ in model.summarySettings.save() }
            .onChange(of: model.summarySettings.automatic) { _, _ in model.summarySettings.save() }
            .onChange(of: model.summarySettings.agentCommand) { _, _ in model.summarySettings.save() }
            .onChange(of: model.summarySettings.agentDirectory) { _, _ in model.summarySettings.save() }
            .onDisappear { model.summarySettings.save() }
            .task(id: model.settingsCategory) {
                if model.settingsCategory == .summary { model.summarySettings.detectAgents() }
            }
    }
    @ViewBuilder private var content: some View {
        switch model.settingsCategory {
        case .general:
            section(String(localized: "Langue"), symbol: "globe") {
                row(String(localized: "Langue de HWYD"), help: String(localized: "Langue de l’interface et de ce que HWYD rédige : synthèses et leurs exports, noms donnés aux nouvelles voix. Les synthèses déjà rédigées gardent leur langue. La langue de transcription reste celle de chaque session. S’applique au prochain lancement.")) {
                    Picker("Langue de HWYD", selection: $model.appLanguage) {
                        ForEach(AppLanguage.allCases) { language in Text(language.title).tag(language) }
                    }.labelsHidden().frame(width: 220)
                }
                if model.languageNeedsRelaunch {
                    row(String(localized: "Relancer pour appliquer"), help: String(localized: "Une capture ou un traitement en cours empêche la relance. Vos notes et modifications sont enregistrées avant.")) {
                        Button("Relancer maintenant") { model.relaunchForLanguage() }.disabled(model.isBusy)
                    }
                }
            }
            section(String(localized: "Apparence"), symbol: "circle.lefthalf.filled") {
                row(String(localized: "Thème")) {
                    Picker("Thème", selection: $model.appearancePreference) {
                        ForEach(AppearancePreference.allCases) { preference in Text(preference.title).tag(preference) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 260)
                }
            }
            section(String(localized: "Pastille d’enregistrement"), symbol: "record.circle") {
                row(String(localized: "Pendant un enregistrement"), help: String(localized: "Une petite fenêtre reste au-dessus des autres applications, y compris en plein écran : durée, niveaux du micro et du son système, pause, reprise et fin de session. Déplacez-la par sa poignée ou ses bords, d’un écran à l’autre ; un clic sur la durée ouvre les notes.")) {
                    Picker("Pastille d’enregistrement", selection: $model.recordingOverlay) {
                        ForEach(RecordingOverlayLayout.allCases, id: \.self) { layout in Text(layout.title).tag(layout) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 300)
                }
            }
            section(String(localized: "Raccourci"), symbol: "keyboard") {
                row(String(localized: "Démarrer ou terminer un enregistrement"), help: String(localized: "Fonctionne aussi quand une autre application est au premier plan. La session prend le dernier type choisi et détecte la langue ; la fenêtre reste en arrière-plan. Sans raccourci, utilisez le menu de la barre des menus.")) {
                    if model.recordingShortcutUnavailable {
                        Label("Déjà utilisé ailleurs", systemImage: "exclamationmark.triangle.fill").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.copper)
                    }
                    ShortcutRecorder(shortcut: $model.recordingShortcut)
                }
            }
            section(String(localized: "Mises à jour"), symbol: "arrow.down.circle") {
                if updater.isAvailable {
                    toggleRow(String(localized: "Rechercher automatiquement"), help: String(localized: "HWYD consulte la liste des versions publiées sur GitHub, une fois par heure au plus. Une annonce de nouvelle version que vous fermez ne revient pas avant 24 heures. Aucune information sur ce Mac ni sur vos sessions n’est envoyée. Pas de recherche pendant un enregistrement."), isOn: $updater.automaticallyChecks)
                    toggleRow(String(localized: "Télécharger et installer automatiquement"), help: String(localized: "La nouvelle version s’installe quand vous quittez HWYD, jamais pendant un enregistrement ou une transcription."), isOn: $updater.automaticallyDownloads)
                        .disabled(!updater.automaticallyChecks)
                    row(updater.isWaitingForIdle ? String(localized: "Mise à jour prête, installée après la session") : String(localized: "Version \(AppVersion.display)")) {
                        if let date = updater.lastCheck {
                            Text("Dernière recherche : \(date.formatted(date: .abbreviated, time: .shortened))").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                        }
                        Button("Rechercher maintenant") { updater.checkForUpdates() }
                            .buttonStyle(StudioButtonStyle(compact: true)).disabled(!updater.canCheckForUpdates)
                    }
                } else {
                    row(String(localized: "Version \(AppVersion.display)")) {
                        Text("Mises à jour désactivées dans cette version de développement").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                    }
                }
            }
            section(String(localized: "Découvrir HWYD"), symbol: "rectangle.stack") {
                row(String(localized: "Présentation guidée")) {
                    Button("Revoir") { model.showSettings = false; model.onboarding.present() }
                        .buttonStyle(StudioButtonStyle(compact: true)).disabled(model.isDemoMode || model.activeCaptureID != nil)
                }
                row(String(localized: "Sessions fictives, sans micro")) {
                    Button(model.isDemoMode ? "Quitter les exemples" : "Explorer des exemples") {
                        model.showSettings = false
                        if model.isDemoMode { model.leaveDemo() } else { model.enterDemo() }
                    }.buttonStyle(StudioButtonStyle(compact: true)).disabled(model.work.isBusy || model.activeCaptureID != nil || model.hasUnsavedChanges)
                }
            }
        case .calendar:
            section(String(localized: "Calendriers suivis"), symbol: "calendar",
                    help: String(localized: "Google Calendar passe par macOS : ajoutez votre compte Google dans l’app Calendrier → Ajouter un compte, puis autorisez HWYD. Les comptes Apple et Outlook synchronisés sont aussi disponibles. Aucun événement n’est modifié.")) {
                CalendarSourcesView(calendar: model.calendar)
            }.disabled(model.isDemoMode)
            section(String(localized: "Rappels de réunion"), symbol: "bell") {
                CalendarRemindersView(calendar: model.calendar)
            }.disabled(model.isDemoMode)
            section(String(localized: "Détection des appels"), symbol: "phone.arrow.down.left") {
                toggleRow(String(localized: "Proposer d’enregistrer les appels"), help: String(localized: "Quand une app tient le micro et joue du son pendant plus de 8 secondes (visio, appel), HWYD propose d’enregistrer. Les outils de dictée ne comptent pas. Rien n’est enregistré sans votre réponse. HWYD regarde seulement quelles apps utilisent le micro et le son : il n’écoute rien."), isOn: $model.conversationDetection)
                ForEach(model.ignoredConversationApps, id: \.self) { IgnoredAppRow(id: $0) }
            }.disabled(model.isDemoMode)
            section(String(localized: "Affichage des alertes"), symbol: "rectangle.on.rectangle",
                    help: String(localized: "Vaut pour les propositions d’enregistrer, les rappels de réunion, « Vous avez fini ? » et les changements de micro.")) {
                row(String(localized: "Afficher"), help: String(localized: "Les notifications macOS suivent les modes de concentration et restent dans le centre de notifications. L’alerte flottante s’affiche en haut de l’écran, au-dessus de toutes les apps, même en plein écran, avec ses boutons visibles.")) {
                    Picker("Afficher", selection: $model.usesFloatingAlerts) {
                        Text("Notifications macOS").tag(false)
                        Text("Alerte flottante").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                if model.usesFloatingAlerts {
                    row(String(localized: "Durée sans réponse"), help: String(localized: "Sans réponse, l’alerte disparaît après ce délai, comme si vous l’aviez fermée. Sans délai, elle reste jusqu’à votre réponse.")) {
                        Picker("Durée sans réponse", selection: $model.floatingAlertLifetime) {
                            ForEach(FloatingAlertLifetime.choices, id: \.self) { lifetime in Text(lifetime.title).tag(lifetime) }
                        }.labelsHidden().frame(width: 220)
                    }
                }
            }.disabled(model.isDemoMode)
            section(String(localized: "Arrêt automatique"), symbol: "stop.circle",
                    help: String(localized: "Avant d’arrêter, HWYD demande « Vous avez fini ? ». Sans réponse, l’enregistrement s’arrête 2 minutes plus tard ; l’audio et les notes sont conservés. Si quelqu’un parle, la question est retirée.")) {
                toggleRow(String(localized: "Quand l’appel semble terminé"), help: String(localized: "1 minute après que l’app de l’appel a lâché le micro ou coupé le son."), isOn: $model.endOfCallStop)
                toggleRow(String(localized: "Après 5 minutes sans parole"), help: String(localized: "Personne n’a parlé, au micro ou dans le son de l’appel. La parole est détectée sur ce Mac par le classifieur de sons de macOS ; rien n’est envoyé ni conservé."), isOn: $model.inactivityStop)
            }.disabled(model.isDemoMode)
        case .audio:
            section(String(localized: "Transcription"), symbol: "text.bubble") {
                row(String(localized: "Langues installées"), help: String(localized: "HWYD détecte la langue de chaque piste parmi ces langues, d’après le début de l’enregistrement. Si une autre langue est reconnue, il propose de l’installer. Modèles Apple Speech, environ 350 Mo par langue, téléchargés une fois. Aucun audio n’est envoyé pour la transcription.")) {
                    Text(model.installedSpeechLocales.isEmpty ? "Aucune" : model.installedSpeechLocales.map { SpeechLanguage.displayName($0) }.joined(separator: ", "))
                        .font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).lineLimit(2).multilineTextAlignment(.trailing)
                    if let locale = model.installingSpeechLocale {
                        ProgressView().controlSize(.small)
                        Text("Installation : \(SpeechLanguage.displayName(locale))…").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                    } else {
                        Menu("Ajouter une langue") {
                            ForEach(model.supportedSpeechLocales.filter { locale in !model.installedSpeechLocales.contains { SpeechLanguage.languageCode(of: $0) == SpeechLanguage.languageCode(of: locale) } }, id: \.self) { locale in
                                Button(SpeechLanguage.displayName(locale)) { model.installSpeechModel(locale) }
                            }
                        }.menuStyle(.button).fixedSize().disabled(model.isDemoMode)
                    }
                }
            }.task { model.refreshSpeechLanguages() }
            section(String(localized: "Séparation des voix"), symbol: "person.2.wave.2") {
                toggleRow(String(localized: "Séparer les voix après transcription"), isOn: $model.diarizationEnabled).disabled(model.isDemoMode)
                row(String(localized: "Modèles de voix · Community-1"), help: String(localized: "Traitement local par piste. Les modèles se téléchargent une fois ; aucune empreinte personnelle n’est créée sans enrôlement explicite.")) {
                    installControl(ready: model.diarizerReady, busy: model.isInstallingDiarizer) { model.installDiarizer() }
                }
            }
            section(String(localized: "Personnes mémorisées"), symbol: "person.crop.circle", help: String(localized: "Les empreintes restent dans le trousseau de ce Mac, jamais dans les exports. Une voix est apprise séparément au micro et en visio ; une personne connue sur un seul des deux peut être proposée sur l’autre, avec un seuil plus strict. Mémorisez une voix depuis les tuiles d’une session.")) {
                if model.people.isEmpty {
                    row(String(localized: "Aucune voix mémorisée")) { EmptyView() }
                }
                ForEach(PeopleSearch.sorted(model.people)) { person in VoicePersonRow(person: person) }
            }.disabled(model.isDemoMode)
        case .summary:
            section(String(localized: "Synthèse"), symbol: "sparkles", help: String(localized: "Une synthèse se lance depuis la session, ou seule quand la session est prête si la génération automatique est activée. Elle est rédigée par l’agent choisi ci-dessous.")) {
                toggleRow(String(localized: "Activer la synthèse"), isOn: summaryBindings.enabled)
                toggleRow(String(localized: "Proposer de raccourcir les sessions qui débordent"), help: String(localized: "Quand l’agent rédige une synthèse et que la session commence ou finit par au moins 10 minutes sans rapport avec la réunion, HWYD vous propose de les retirer. Rien n’est retiré sans votre accord."), isOn: summaryBindings.suggestTrim)
                    .disabled(!model.summarySettings.enabled)
                toggleRow(String(localized: "Générer automatiquement"), help: String(localized: "La synthèse démarre seule 10 secondes après que la session est prête : transcript terminé et chaque voix nommée, confirmée ou ignorée. Une tentative par version du transcript, jusqu’à obtenir une synthèse ; ensuite, la régénérer reste votre choix. Les sessions terminées avant l’activation ne sont pas traitées. L’agent reçoit alors la session sans autre action de votre part."), isOn: summaryBindings.automatic)
                    .disabled(!model.summarySettings.enabled)
                agentSummaryRows
            }.disabled(model.isDemoMode)
            .onAppear {
                customAgent = ACPAgentPreset.preset(for: model.summarySettings.agentCommand) == nil
                if !model.summarySettings.enabled { model.summarySettings.detectAgents() }
                model.summarySettings.checkAgent()
            }
            .onChange(of: model.summarySettings.agentCommand) { model.summarySettings.checkAgent() }
            .onChange(of: model.summarySettings.enabled) { model.summarySettings.checkAgent() }
        case .agents:
            section(String(localized: "Agents de ce Mac"), symbol: "person.badge.key") {
                Text("Ils lisent les synthèses, décisions et transcripts de vos sessions. Ils ne modifient rien et n’accèdent jamais à l’audio ni aux empreintes vocales.")
                    .font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                let agents = model.agentAccess.filter { (model.agentAccessStates[$0.id] ?? .agentMissing) != .agentMissing }
                if agents.isEmpty {
                    agentRow(String(localized: "Aucun agent pris en charge sur ce Mac"), detail: String(localized: "Claude Desktop, Claude Code, Codex et Gemini CLI reçoivent l’accès en un clic une fois installés.")) { EmptyView() }
                }
                ForEach(agents, id: \.id) { agent in
                    let state = model.agentAccessStates[agent.id] ?? .agentMissing
                    agentRow(agent.name, detail: agent.detail(state, pending: model.agentAccessPending.contains(agent.id)),
                             warning: state == .disabled || state == .unsupportedLocation || state == .outdated) { AgentAccessControl(agent: agent) }
                }
                agentRow(String(localized: "Autre agent"), detail: String(localized: "Cursor, VS Code… : ajoutez HWYD à sa configuration MCP.")) {
                    Button("Copier la configuration") { model.copyMCPConfiguration() }.buttonStyle(StudioButtonStyle(compact: true))
                }
            }.onAppear { model.refreshAgentAccess() }
        case .data:
            section(String(localized: "Audio"), symbol: "hourglass") {
                agentRow(String(localized: "Effacer l’audio"), detail: String(localized: "Le transcript, les notes et la synthèse sont conservés."),
                         help: String(localized: "Passé ce délai, l’audio d’une session est effacé de ce Mac. Une session sans audio ne peut plus être écoutée ni retranscrite. Une session sans transcript ou avec des voix à nommer garde son audio jusqu’à ce que vous la traitiez ou l’effaciez.")) {
                    Picker("Effacer l’audio", selection: Binding(get: { model.audioRetention }, set: { model.requestAudioRetention($0) })) {
                        ForEach([AudioRetention.oneDay, .oneWeek, .oneMonth, .threeMonths, .never], id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().fixedSize()
                }
                if model.store != nil || model.audioUsage != nil { AudioUsageRow(usage: model.audioUsage) }
                if let retained = model.audioUsage?.retained, !retained.isEmpty { RetainedAudioRow(items: retained) }
            }.disabled(model.isDemoMode)
                .task { await model.measureAudio() }
                .onChange(of: model.work.revision) { _, _ in model.refreshAudioUsageIfNeeded() }
            section(String(localized: "Données locales"), symbol: "internaldrive") {
                row(String(localized: "Dossier de données")) {
                    Button("Ouvrir") { NSWorkspace.shared.open(model.dataDirectory) }.buttonStyle(StudioButtonStyle(compact: true))
                }
            }
            section(String(localized: "Publication"), symbol: "externaldrive.connected.to.line.below") {
                row(String(localized: "Dossier de publication")) {
                    if !model.exportDirectory.isEmpty {
                        Text(model.exportDirectory).font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    }
                    Button("Choisir…") { model.chooseExportDirectory() }.buttonStyle(StudioButtonStyle(compact: true))
                }
            }.disabled(model.isDemoMode)
        }
    }
    @ViewBuilder private var agentSummaryRows: some View {
        let chosen = customAgent ? nil : ACPAgentPreset.preset(for: model.summarySettings.agentCommand)
        row(String(localized: "Agent"), help: String(localized: "L’agent qui rédige vos synthèses. « Autre agent… » accepte tout agent compatible ACP (Agent Client Protocol), indiqué par sa commande.")) {
            Menu {
                ForEach(ACPAgentPreset.all) { preset in
                    let installed = model.summarySettings.detectedAgents.contains(preset.command)
                        || model.summarySettings.installableAgents.contains(preset.command)
                    Button {
                        customAgent = false
                        model.summarySettings.agentCommand = preset.command
                    } label: {
                        if chosen == preset { Label(preset.name, systemImage: "checkmark") }
                        else { Text(installed ? preset.name : String(localized: "\(preset.name) (non installé)")) }
                    }
                }
                Divider()
                Button {
                    // The current command stays until the user types another: looking costs nothing.
                    customAgent = true
                } label: {
                    if chosen == nil { Label(String(localized: "Autre agent…"), systemImage: "checkmark") } else { Text("Autre agent…") }
                }
            } label: {
                Text(chosen?.name ?? String(localized: "Autre agent"))
            }.fixedSize()
        }
        // The command is a detail of the agents HWYD does not know: a known agent fills it on its own.
        if chosen == nil {
            row(String(localized: "Commande de l’agent"), help: String(localized: "La commande qui démarre l’agent ACP, exécutée dans un shell de connexion.")) {
                TextField("mon-agent --acp", text: summaryBindings.agentCommand).textFieldStyle(.roundedBorder).frame(width: 260)
                    .font(.system(size: Studio.Size.caption, design: .monospaced))
                    .accessibilityLabel("Commande de l’agent")
            }
        }
        if !customAgent { agentReadinessRow }
        agentModelRow
        row(String(localized: "Dossier de travail"), help: String(localized: "L’agent démarre dans ce dossier. Choisissez celui où il trouve son contexte : instructions, mémoire, notes.")) {
            Text(model.summarySettings.agentDirectory).font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).lineLimit(1).truncationMode(.middle)
            Button("Choisir…") { model.chooseSummaryAgentDirectory() }.buttonStyle(StudioButtonStyle(compact: true))
        }
        Text("L’agent reçoit le titre, le transcript et les noms des voix, et peut consulter son propre contexte pour situer les personnes et les projets. Ce qu’il en tire apparaît dans une section Contexte, à part. Il remet la synthèse à HWYD par l’outil submit_summary ; HWYD refuse ses demandes d’écriture, de suppression ou d’exécution. Les autorisations déjà accordées dans la configuration de l’agent restent les siennes.")
            .font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(Studio.line.opacity(0.55)).frame(height: 0.5) }
    }
    /// While summaries are on, whether the chosen agent can write them, and the one click that
    /// fixes what is missing, or why it cannot be fixed here.
    @ViewBuilder private var agentReadinessRow: some View {
        let settings = model.summarySettings
        if settings.enabled, !settings.isDemo, let preset = ACPAgentPreset.preset(for: settings.agentCommand) {
            let title = String(localized: "État de l’agent")
            if settings.installingAgent == preset.command {
                agentRow(title, detail: settings.signingInAgent != nil && (preset == .claudeDesktop || preset == .claude)
                         ? String(localized: "Claude Desktop ne partage pas sa connexion : connectez-vous une fois, avec le même compte.") : nil) {
                    ProgressView().controlSize(.small)
                    if settings.signingInAgent != nil {
                        Text("Validez la connexion dans le navigateur…").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                        Button("Annuler") { settings.cancelAgentSetup() }.buttonStyle(StudioButtonStyle(compact: true))
                    } else if settings.agentReadiness == .installable {
                        Text("Installation…").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                    } else {
                        Text("Connexion…").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                    }
                }
            } else {
                switch settings.agentReadiness {
                case .unknown:
                    agentRow(title, detail: nil) {
                        ProgressView().controlSize(.small)
                        Text("Vérification…").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                    }
                case .ready:
                    agentRow(title, detail: nil) {
                        Label("Prêt", systemImage: "checkmark.circle.fill").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.mint)
                    }
                case .installable:
                    agentRow(title, detail: String(localized: "\(preset.name) n’est pas encore relié à HWYD : aucune synthèse ne peut être rédigée."), warning: true) {
                        Button("Installer et connecter") { settings.setUpChosenAgent() }.buttonStyle(StudioButtonStyle(compact: true))
                            .disabled(settings.installingAgent != nil)
                    }
                case .needsSignIn:
                    agentRow(title, detail: String(localized: "\(preset.name) n’est pas connecté à votre compte : aucune synthèse ne peut être rédigée."), warning: true) {
                        Button("Se connecter") { settings.setUpChosenAgent() }.buttonStyle(StudioButtonStyle(compact: true))
                            .disabled(settings.installingAgent != nil)
                    }
                case .unavailable:
                    let other = ACPAgentPreset.all.first { $0 != preset && settings.detectedAgents.contains($0.command) }
                    agentRow(title, detail: preset == .claudeDesktop || preset == .claude
                             ? String(localized: "Installez Claude Desktop et ouvrez-le pour qu’il télécharge Claude Code, puis réessayez.")
                             : String(localized: "\(preset.name) est introuvable sur ce Mac : aucune synthèse ne peut être rédigée. Installez-le, ou choisissez un autre agent."), warning: true) {
                        if let other {
                            Button(String(localized: "Utiliser \(other.name)")) { settings.agentCommand = other.command }
                                .buttonStyle(StudioButtonStyle(compact: true))
                        }
                        Button("Vérifier à nouveau") { settings.checkAgent() }.buttonStyle(StudioButtonStyle(compact: true))
                    }
                }
            }
        }
    }
    /// The model the agent writes summaries with, among those it offers, once it could be asked.
    @ViewBuilder private var agentModelRow: some View {
        let settings = model.summarySettings
        let title = String(localized: "Modèle")
        let help = String(localized: "Le modèle que l’agent utilise pour vos synthèses, parmi ceux qu’il propose. « Celui de l’agent » garde le modèle de sa propre configuration. Un modèle plus léger coûte moins et suffit souvent pour une synthèse.")
        if settings.enabled, !settings.isDemo {
            switch settings.modelOffer {
            case .unknown:
                EmptyView()
            case .loading:
                row(title, help: help) {
                    ProgressView().controlSize(.small)
                    Text("Recherche des modèles…").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                }
            case .failed:
                agentRow(title, detail: String(localized: "Les modèles proposés par l’agent n’ont pas pu être lus."), warning: true, help: help) {
                    Button("Réessayer") { settings.loadModels(again: true) }.buttonStyle(StudioButtonStyle(compact: true))
                }
            case .offered(let offer) where offer.models.isEmpty:
                agentRow(title, detail: String(localized: "Cet agent ne permet pas de choisir son modèle : il utilise celui de sa configuration."), help: help) { EmptyView() }
            case .offered(let offer):
                // The agent's own "default" entry is what « Celui de l’agent » already offers.
                let models = offer.models.filter { $0.id != "default" }
                let chosen = settings.agentModel
                let agentDefault = offer.models.first { $0.id == offer.current }?.name
                let defaultName = agentDefault.map { String(localized: "Celui de l’agent (\($0))") } ?? String(localized: "Celui de l’agent")
                let missing = chosen.map { id in !offer.models.contains { $0.id == id } } ?? false
                agentRow(title, detail: missing ? String(localized: "L’agent ne propose plus ce modèle : les synthèses utilisent celui de l’agent. Choisissez-en un autre.") : nil, warning: missing, help: help) {
                    Menu {
                        Button { settings.chooseModel(nil) } label: {
                            if chosen == nil { Label(defaultName, systemImage: "checkmark") } else { Text(defaultName) }
                        }
                        Divider()
                        ForEach(models) { option in
                            Button { settings.chooseModel(option.id) } label: {
                                if chosen == option.id { Label(option.name, systemImage: "checkmark") } else { Text(option.name) }
                            }
                        }
                    } label: {
                        Text(chosen.map { id in offer.models.first { $0.id == id }?.name ?? id } ?? defaultName)
                    }.fixedSize()
                }
            }
        }
    }
    /// The state comes first; the action stays available to repair an installation.
    @ViewBuilder private func installControl(ready: Bool, busy: Bool, action: @escaping () -> Void) -> some View {
        if busy {
            ProgressView().controlSize(.small)
            Text("Installation…").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
        } else {
            if ready { Label("Installé", systemImage: "checkmark.circle.fill").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.mint) }
            Button(ready ? "Réinstaller" : "Installer", action: action)
                .buttonStyle(StudioButtonStyle(compact: true)).disabled(model.isDemoMode)
        }
    }
    private func section<Content: View>(_ title: String, symbol: String, help: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(Studio.mint)
                Eyebrow(text: title)
                if let help { HelpButton(text: help) }
            }.frame(minHeight: 22).padding(.bottom, 10)
            content()
        }.padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading).background(Studio.surface, in: RoundedRectangle(cornerRadius: 10))
    }
    /// One setting per line: label on the left, control on the right.
    private func row<Control: View>(_ title: String, help: String? = nil, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: Studio.Size.body))
            if let help { HelpButton(text: help) }
            Spacer(minLength: 12)
            control()
        }.frame(minHeight: 26).padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(Studio.line.opacity(0.55)).frame(height: 0.5) }
    }
    /// An agent: its name, one line on where the access applies or what to do, then its control.
    private func agentRow<Control: View>(_ title: String, detail: String?, warning: Bool = false, help: String? = nil, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: Studio.Size.body))
                    if let help { HelpButton(text: help) }
                }
                if let detail {
                    Text(detail).font(.system(size: Studio.Size.caption)).foregroundStyle(warning ? Studio.copper : Studio.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control()
        }.frame(minHeight: 26).padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(Studio.line.opacity(0.55)).frame(height: 0.5) }
    }
    private func toggleRow(_ title: String, help: String? = nil, isOn: Binding<Bool>) -> some View {
        row(title, help: help) {
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Studio.mint)
        }
    }
}

/// An application never proposed for recording, by bundle identifier or by path when it has none.
/// Where it is installed is looked up once, not at each rendering of the settings.
struct IgnoredAppRow: View {
    @EnvironmentObject var model: AppModel
    let id: String
    @MainActor private static var installed: [String: URL?] = [:]

    var body: some View {
        let app = Self.installed[id] ?? {
            let url = id.hasPrefix("/") ? URL(fileURLWithPath: id) : NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            Self.installed[id] = .some(url)
            return url
        }()
        HStack(spacing: 8) {
            if let app { Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 20, height: 20) }
            VStack(alignment: .leading, spacing: 2) {
                Text(app.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id).font(.system(size: Studio.Size.body))
                Text("App ignorée : son micro ne déclenche aucune proposition.").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
            }
            Spacer(minLength: 12)
            Button("Ne plus ignorer") { model.ignoredConversationApps.removeAll { $0 == id } }.buttonStyle(StudioButtonStyle(compact: true)).disabled(model.isDemoMode)
        }.frame(minHeight: 26).padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(Studio.line.opacity(0.55)).frame(height: 0.5) }
    }
}

/// One remembered person: what their voice print holds, session by session, and how to withdraw it.
struct VoicePersonRow: View {
    @EnvironmentObject var model: AppModel
    let person: VoicePerson
    @State var expanded = false
    @State private var confirmation: Confirmation?
    private enum Confirmation: Identifiable { case erase, oppose; var id: Self { self } }
    private var status: String {
        if person.opposed { return String(localized: "Exclue de la reconnaissance") }
        let channels = person.channels.map(\.label)
        return channels.isEmpty ? String(localized: "Aucune empreinte") : channels.joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    expanded.toggle()
                    if expanded { model.loadVoiceSources(of: person.id) }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Studio.muted)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Text(person.name).font(.system(size: Studio.Size.body))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(person.opposed || person.channels.isEmpty)
                    .accessibilityLabel(expanded ? "Masquer le détail de \(person.name)" : "Afficher le détail de \(person.name)")
                Spacer(minLength: 12)
                Text(status).font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                if person.opposed {
                    Button("Réessayer l’effacement") { model.opposeVoice(of: person) }
                        .buttonStyle(StudioButtonStyle(compact: true))
                        .help("Supprime de nouveau toutes ses empreintes, si un effacement précédent a échoué.")
                    Button("Lever l’exclusion") { model.liftOpposition(person) }.buttonStyle(StudioButtonStyle(compact: true))
                        .help("\(person.name) pourra de nouveau être reconnue après une nouvelle mémorisation.")
                } else {
                    Menu("Effacer") {
                        Button("Effacer l’empreinte…") { confirmation = .erase }.disabled(person.channels.isEmpty)
                        Button("Effacer et opposer…") { confirmation = .oppose }
                    }.menuStyle(.borderlessButton).fixedSize()
                }
            }.frame(minHeight: 26).padding(.vertical, 8)
            if expanded { contributions.padding(.leading, 16).padding(.bottom, 8) }
        }
        .overlay(alignment: .top) { Rectangle().fill(Studio.line.opacity(0.55)).frame(height: 0.5) }
        .confirmationDialog(confirmation == .oppose ? "Effacer et opposer \(person.name) ?" : "Effacer l’empreinte de \(person.name) ?",
                            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible) {
            if confirmation == .oppose {
                Button("Effacer et opposer", role: .destructive) { model.opposeVoice(of: person) }
            } else {
                Button("Effacer l’empreinte", role: .destructive) { model.forgetVoice(of: person) }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(confirmation == .oppose
                 ? "Toutes ses empreintes sont supprimées et sa voix ne pourra plus être mémorisée ni reconnue, jusqu’à ce que vous leviez l’exclusion."
                 : "Toutes ses empreintes sont supprimées. Le nom reste dans vos sessions ; sa voix pourra être mémorisée à nouveau.")
        }
        .onChange(of: person.channels) { _, channels in if channels.isEmpty { expanded = false } }
    }
    /// Samples grouped by session; one withdrawal removes the session from both channels.
    @ViewBuilder private var contributions: some View {
        if let items = model.voiceContributions[person.id] {
            let sessions = Dictionary(grouping: items, by: \.recordingID).sorted { ($0.value.compactMap(\.addedAt).max() ?? .distantPast) > ($1.value.compactMap(\.addedAt).max() ?? .distantPast) }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(sessions, id: \.key) { recordingID, group in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(recordingID)).font(.system(size: Studio.Size.body)).lineLimit(1)
                            Text(detail(group)).font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                        }
                        Spacer(minLength: 12)
                        Button("Retirer") { model.withdrawVoiceSource(recordingID, of: person) }
                            .buttonStyle(StudioButtonStyle(compact: true))
                            .help("Retire de l’empreinte ce que cette session y a ajouté.")
                    }
                }
            }
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Lecture du trousseau…").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
            }
        }
    }
    private func title(_ id: UUID?) -> String {
        guard let id else { return String(localized: "Avant la version 0.9 · session inconnue") }
        return model.recordings.first { $0.id == id }?.title ?? String(localized: "Session supprimée")
    }
    private func detail(_ group: [VoiceContribution]) -> String {
        let parts = group.sorted { $0.channel.rawValue < $1.channel.rawValue }.map { "\($0.channel.label) · " + String(localized: "\($0.count) exemple(s)") }
        let date = group.compactMap(\.addedAt).max().map { " · " + $0.formatted(date: .abbreviated, time: .omitted) } ?? ""
        return parts.joined(separator: ", ") + date
    }
}

/// Click, then press the new combination. Escape cancels, Delete clears the shortcut.
struct ShortcutRecorder: View {
    @Binding var shortcut: RecordingShortcut?
    @State private var listening = false
    @State private var monitor: Any?
    var body: some View {
        HStack(spacing: 6) {
            Button { listening ? stop() : listen() } label: {
                Text(listening ? String(localized: "Appuyez sur un raccourci…") : shortcut?.display ?? String(localized: "Aucun"))
                    .font(.system(size: Studio.Size.body, design: listening ? .default : .monospaced)).frame(minWidth: 120)
            }.buttonStyle(StudioButtonStyle(primary: listening, compact: true))
                .accessibilityLabel(listening ? String(localized: "Enregistrement du raccourci") : String(localized: "Raccourci : \(shortcut?.display ?? String(localized: "aucun"))"))
            if shortcut != nil && !listening {
                Button { shortcut = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(Studio.muted)
                    .help("Supprimer le raccourci").accessibilityLabel("Supprimer le raccourci")
            } else if shortcut == nil && !listening {
                Button("Par défaut") { shortcut = .standard }.buttonStyle(StudioButtonStyle(compact: true))
            }
        }.onDisappear(perform: stop)
    }
    private func listen() {
        listening = true
        // The current shortcut is released while listening, so pressing it again can be recorded.
        GlobalHotKey.shared.unregister()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch Int(event.keyCode) {
            case kVK_Escape: stop()
            case kVK_Delete, kVK_ForwardDelete: shortcut = nil; stop()
            default:
                guard let recorded = RecordingShortcut(event: event) else { NSSound.beep(); return nil }
                shortcut = recorded; stop()
            }
            return nil
        }
    }
    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if listening { listening = false; AppRoot.model.reloadRecordingShortcut() }
    }
}

/// What one agent's access is, or the action that gives it: the same in the settings and the tour.
struct AgentAccessControl: View {
    @EnvironmentObject var model: AppModel
    let agent: any AgentAccess
    var body: some View {
        if model.agentAccessWorking.contains(agent.id) {
            ProgressView().controlSize(.small)
        } else {
            control
        }
    }
    @ViewBuilder private var control: some View {
        switch model.agentAccessStates[agent.id] ?? .agentMissing {
        case .granted:
            Label("Accès donné", systemImage: "checkmark.circle.fill").font(.system(size: Studio.Size.body)).foregroundStyle(Studio.mint)
        case .disabled:
            Text("Désactivé").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.copper)
        case .available:
            let pending = model.agentAccessPending.contains(agent.id)
            Button(pending ? String(localized: "Rouvrir") : String(localized: "Donner accès")) { model.grantAgentAccess(agent.id) }
                .buttonStyle(StudioButtonStyle(compact: true)).disabled(model.isDemoMode)
        case .outdated:
            Button("Réparer") { model.grantAgentAccess(agent.id) }
                .buttonStyle(StudioButtonStyle(compact: true)).disabled(model.isDemoMode)
        case .unsupportedLocation:
            Text("Indisponible").font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
        case .agentMissing:
            EmptyView()
        }
    }
}

/// The disk space audio takes, as a bar by age of the sessions.
private struct AudioUsageRow: View {
    let usage: AudioUsage?
    private let colors = [Studio.mint, Studio.mint.opacity(0.6), Studio.mint.opacity(0.35), Studio.muted.opacity(0.45)]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Audio sur ce Mac").font(.system(size: Studio.Size.body))
                Spacer(minLength: 12)
                if let usage {
                    Text("\(usage.total.formatted(.byteCount(style: .file))) · \(usage.sessions) session(s)")
                        .font(.system(size: Studio.Size.caption, design: .monospaced)).foregroundStyle(Studio.muted)
                } else { ProgressView().controlSize(.small) }
            }
            if let usage, usage.total > 0, !usage.bands.isEmpty {
                let measured = max(1, usage.bands.reduce(0) { $0 + $1.bytes })
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(Array(usage.bands.enumerated()), id: \.element.id) { index, band in
                            RoundedRectangle(cornerRadius: 2).fill(color(index, of: usage))
                                .frame(width: max(2, (geo.size.width - CGFloat(usage.bands.count - 1) * 2) * CGFloat(band.bytes) / CGFloat(measured)))
                        }
                    }
                }.frame(height: 8).accessibilityHidden(true)
                HStack(spacing: 14) {
                    ForEach(Array(usage.bands.enumerated()), id: \.element.id) { index, band in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(color(index, of: usage)).frame(width: 8, height: 8)
                            Text(band.title).foregroundStyle(Studio.muted)
                            Text(band.bytes.formatted(.byteCount(style: .file))).foregroundStyle(Studio.text)
                        }.accessibilityElement(children: .combine)
                    }
                }.font(.system(size: Studio.Size.caption))
            }
        }.padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(Studio.line.opacity(0.55)).frame(height: 0.5) }
    }
    private func color(_ index: Int, of usage: AudioUsage) -> Color { colors[min(usage.bands[index].rank, colors.count - 1)] }
}

/// Sessions past the retention delay that still keep their audio, with direct actions to open or erase them.
struct RetainedAudioRow: View {
    @EnvironmentObject var model: AppModel
    let items: [AudioUsage.Retained]
    @State var expanded = false
    private var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Studio.muted)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Text("Audio conservé au-delà du délai").font(.system(size: Studio.Size.body))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(expanded ? String(localized: "Masquer les sessions conservées au-delà du délai")
                                        : String(localized: "Afficher les sessions conservées au-delà du délai"))
                Spacer(minLength: 12)
                Text("\(totalBytes.formatted(.byteCount(style: .file))) · \(items.count) session(s)")
                    .font(.system(size: Studio.Size.caption, design: .monospaced)).foregroundStyle(Studio.muted)
            }.frame(minHeight: 26).padding(.vertical, 8)
            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.system(size: Studio.Size.body)).lineLimit(1)
                                HStack(spacing: 0) {
                                    Text(verbatim: "\(item.date.formatted(date: .abbreviated, time: .omitted)) · \(item.bytes.formatted(.byteCount(style: .file))) · ")
                                        .foregroundStyle(Studio.muted)
                                    Text(item.hold.title).foregroundStyle(item.hold.needsAttention ? Studio.copper : Studio.muted)
                                }.font(.system(size: Studio.Size.caption)).lineLimit(1)
                            }
                            Spacer(minLength: 12)
                            Button("Ouvrir") { model.openSession(item.id) }
                                .buttonStyle(StudioButtonStyle(compact: true))
                            Button("Effacer l’audio…") { model.requestEraseAudio(id: item.id) }
                                .buttonStyle(StudioButtonStyle(compact: true))
                                .disabled(item.hold == .processing)
                        }
                    }
                }.padding(.leading, 16).padding(.bottom, 8)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Studio.line.opacity(0.55)).frame(height: 0.5) }
    }
}

private extension AudioRetentionHold {
    var title: String {
        switch self {
        case .processing: String(localized: "Traitement en cours")
        case .failedTranscription: String(localized: "Transcription en échec")
        case .noTranscript: String(localized: "Sans transcript")
        case .emptyTranscript: String(localized: "Aucune parole reconnue")
        case .voicesToName(let count): String(localized: "\(count) voix à nommer")
        case .playing: String(localized: "En cours de lecture")
        case .scheduled: String(localized: "Effacé dans l’heure")
        }
    }
    var needsAttention: Bool {
        switch self {
        case .failedTranscription, .noTranscript, .emptyTranscript, .voicesToName: true
        case .processing, .playing, .scheduled: false
        }
    }
}
