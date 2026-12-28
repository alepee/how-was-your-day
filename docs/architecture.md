# How Was Your Day : plan d'architecture (brouillon v0.1)

> App macOS native, barre de menus, qui enregistre, transcrit, diarise et nomme les speakers d'une réunion, entièrement on-device, et expose le résultat en Markdown (frontmatter YAML) dans un dossier au choix. L'app est **autonome** : aucun memory system, skill ou agent n'est requis pour qu'elle soit utile ; ils ne sont que des consommateurs possibles de ses notes.
> Statut : brouillon révisé le 2026-10-23 après deux passes de revue (vérifications factuelles, revue d'architecture). Les points **[spike]** sont à trancher par expérimentation.
> Ce plan décrit l'intention. Ce qui est réellement en place et les écarts acceptés sont au § 15 (état actuel et cible) ; l'architecture applicative en place est décrite au § 11.

## 1. Positionnement, objectifs et non-objectifs

**Positionnement (décision du 2026-10-23)** : création originale en Swift, inspirée d'Anarlog (MIT, Rust/Tauri) sans le forker. Vocation **general usage** : la réunion est un cas parmi d'autres. L'unité de base est une **session de capture** (réunion visio, réunion en salle, appel, conversation informelle, mémo vocal, session ad hoc déclenchée à la main), avec ou sans événement calendrier. L'app produit une note par session, auto-suffisante et lisible telle quelle (Obsidian, Tolaria, éditeur). Tout consommateur aval (un skill, un agent, un script) reste libre d'en dériver ce qu'il veut depuis le frontmatter.

**Objectifs**
- Fonctionner quelle que soit la source : Google Meet (navigateur), Gather, Slack Huddle, appel, ou aucune application (conversation en salle autour du laptop, mémo vocal).
- Attribuer chaque segment à une personne nommée, avec une mémoire des voix qui s'améliore de réunion en réunion.
- Traitement audio et texte entièrement local. Limite à documenter : si l'utilisateur branche des agents sur le dossier de sortie, les transcripts peuvent partir vers des LLM cloud ; c'est son choix, hors du périmètre de l'app.
- **Découplage** : l'app ne connaît ni `dusk`, ni `dawn`, ni le vault. Le contrat d'intégration est le format des fichiers de sortie (§ 7), stable et documenté.
- Sortie exploitable par un agent sans API : fichiers Markdown + JSON.

**Non-objectifs (v1)**
- Micro virtuel exposé aux autres apps (v2, voir § 8 : la capture et le pipeline restent intacts, le micro virtuel est une branche de sortie séparée).
- Écoute permanente (« always on ») : écarté.
- Transcription affichée en temps réel pendant la réunion.
- Résumé obligatoire : la synthèse et les action items sont **opt-in**, via un agent ACP choisi dans les réglages (§ 12). Sans agent, un enregistrement reste complet (audio, transcript, notes).
- Voice Isolation ou tout traitement « un seul locuteur proche » sur la piste **capturée** : il détruit la salle et l'hybride. L'isolation n'a sa place que sur la branche micro virtuel (§ 8), en aval de tout.

## 2. Vue d'ensemble

```
┌──────────────────────────────────────────────────────────────────┐
│ App barre de menus (SwiftUI)                                     │
│  - état enregistrement, toggle, raccourci global                 │
│  - notifications calendrier « rejoindre et enregistrer »         │
│  - enregistrement en 1 clic + notepad de session                 │
│  - capture audio (dans le process app)                           │
│  - fenêtre de relecture / correction des speakers                │
└───────────────┬──────────────────────────────────────────────────┘
                │ dossier de réunion sur disque
┌───────────────▼──────────────────────────────────────────────────┐
│ Pipeline : exécutable CLI embarqué (CoreML), un run par réunion  │
│  1. ASR par piste    SpeechAnalyzer (macOS 26) [repli Parakeet]  │
│  2. Écho             rejet des zones micro corrélées au système  │
│  3. Diarisation      Pyannote community-1 (FluidAudio offline)   │
│                      [challenger : WHO]                          │
│  4. Alignement       par mot, découpe aux changements de speaker │
│  5. Embeddings       WeSpeaker 256-d (FluidAudio) par cluster    │
│  6. Identité         catégories de canal, seuil + marge,         │
│                      affectation hongroise, calendrier en a priori│
└───────────────┬──────────────────────────────────────────────────┘
                │
┌───────────────▼──────────────────────────────────────────────────┐
│ Store local (SQLite + fichiers)                                  │
│  - réunions, segments, personnes (vecteurs : trousseau seul)     │
│  - audio brut ; cible : rétention et chiffrement (§ 15)          │
└───────────────┬──────────────────────────────────────────────────┘
                │ export (sans vecteurs)
┌───────────────▼──────────────────────────────────────────────────┐
│ Dossier de sortie (Markdown + JSON, contrat public)              │
│  meeting-YYYY-MM-DD-<slug>.md  +  .json (segments, scores)       │
└──────────────────────────────────────────────────────────────────┘
```

Deux process de traitement : l'app (UI + capture) et le CLI de pipeline ; le serveur MCP (§ 13) est un troisième exécutable. Un crash ou un pic mémoire CoreML ne tue jamais la capture ; le CLI est testable seul, relançable par un agent, et permet de retraiter d'anciennes réunions quand un modèle change.

## 3. Capture

| Besoin | Mécanisme | Notes |
|---|---|---|
| Audio des distants, quelle que soit l'app | Core Audio process tap **global** : `CATapDescription(stereoGlobalTapButExcludeProcesses: [self])`, macOS 14.2+ | Meet est dans Chrome/Safari, Gather et Slack sont des apps Electron : un tap global évite toute liste de process. Permission TCC dédiée `kTCCServiceAudioCapture` (`NSAudioCaptureUsageDescription`), distincte de l'enregistrement d'écran, sans API de pré-vérification. |
| Ma voix et la salle | Micro **brut**, sans voice processing | VPIO (AEC, débruitage, AGC) est réglé pour un locuteur proche : atténue les voix lointaines, coupe en parole simultanée, duck les autres apps, et échoue (-10875) quand entrée et sortie sont sur des devices différents (AirPods + haut-parleurs Mac). |
| Synchronisation | Tap et micro dans **un seul aggregate device** avec compensation de dérive, un seul IOProc. Exception (0.10.0) : si le micro et le tap n'ont pas la même fréquence, typiquement un casque Bluetooth en mode appel (HFP, 16 kHz), deux horloges séparées, alignées par le writer sur l'horloge hôte | Deux horloges séparées dérivent d'environ 450 ms sur 2h30. Un aggregate n'offre que les fréquences de son sous-device et ne rééchantillonne pas (spike du 2026-11-10, MOMENTUM 3), d'où la compensation logicielle dans ce cas. |
| Écho des distants sur le micro | Traité **après coup** : fenêtres où la piste système est active et le micro corrélé = écho, rejetées ; un cluster micro qui suit l'activité système est écarté | Remplace l'AEC. **[spike]** : qualité de ce rejet en hybride avec haut-parleurs du Mac. |
| Stockage | Fichiers CAF par tranches de 5 min, 16 kHz mono par piste : `.partial.caf` en PCM Int16 pendant la capture (récupérable après crash), puis scellés hors fil temps réel en FLAC 16 bits dans `.caf` (`AudioEncoding`, repli PCM Int16 sous 4 608 frames / 0,29 s, et sur place si l'encodage échoue, disque plein par exemple). Les anciens chunks PCM sont réencodés en place par une tâche de fond du `WorkCoordinator` | Un WAV unique laisse un en-tête invalide en cas de crash ; le FLAC est sans perte par rapport au PCM 16 bits enregistré et prend nettement moins de place. Passer d'anciens chunks Float32 à 16 bits réduit la précision de façon négligeable pour la parole. |
| Changement de device | Le graphe est recréé sur le micro choisi, avec une horloge hôte commune. Une nouvelle entrée par défaut est proposée, jamais imposée ; un micro qui disparaît cède la place à l'entrée par défaut ; un changement de sortie reconstruit le tap sans arrêter la session | AirPods connectés en cours de réunion. Voir « Audio capture » (§ 11). |
| Permissions | Micro, audio système, calendrier (accès complet), notifications, Automation (navigateur) | Audio recording requires no screen access. A screenshot uses the system window picker on demand. |

## 4. Pipeline

| Étape | Modèle / mécanisme | Alternative | Remarques |
|---|---|---|---|
| ASR | SpeechAnalyzer `SpeechTranscriber`, locale choisie par session ou détectée par piste (0.11.0, voir [design technique](technical-design.md)), attribut `audioTimeRange` par token, **au fil de l'eau par tranche de 5 min et par piste** (cible, non implémentée : aujourd'hui la transcription démarre après l'arrêt de la session, voir § 15) | Parakeet TDT 0.6B v3 (FluidAudio, 25 langues dont français), WhisperKit | **[spike]** : présence de `fr-FR` dans `supportedLocales`, timestamps par mot, code-switching fr/en (une locale par session, à tester). |
| VAD | Aucun dédié | Silero v6 (FluidAudio) seulement si besoin de filtrer musique/notifs sur la piste système | Pyannote et SpeechAnalyzer ont le leur. |
| Diarisation | **Pyannote community-1 offline** (FluidAudio `OfflineDiarizerManager` : segmentation powerset, WeSpeaker, VBx), sortie exclusive, par piste, **en fin de réunion** sur le fichier complet | NVIDIA Nemotron 3 diarization (challenger : 8 speakers, ~100 Mo, CoreML/MLX, pas d'embeddings, NVIDIA Open Model License) ; Pyannote 3.1 allégé en repli si trop lourd ; WHO en 3e option seulement si sa licence source-available et son ping mensuel conviennent | Le défaut doit tenir sur le cas difficile (micro en salle). Sortformer écarté : 4 slots fixes. `max_speakers` = invités calendrier + 2, jamais un nombre exact. |
| Alignement | Chaque mot va au speaker qui recouvre le plus son intervalle ; phrases ASR découpées aux changements de speaker ; tours < 0,5 s ou 2 mots absorbés sauf aux frontières de piste | ASR par tour de parole, seulement en rattrapage des zones de faible confiance | Le vote par phrase attribue faussement toute phrase qui chevauche un changement. |
| Traitement des voix | Après l'alignement : écho probable, proposition de découpage d'une voix qui regroupe deux personnes, regroupement des doublons, identification, voix trop brèves. Réutilise les embeddings par fenêtre de la diarisation (`exposeChunkEmbeddings`) | | Schéma, règles et seuils mesurés dans [voice-post-processing.md](voice-post-processing.md). |
| Embeddings | WeSpeaker v2, 256-d, FluidAudio `embedSpans` / `extractEmbedding` | | Embedder un **cluster entier** (≥ 10-20 s de parole propre, hors chevauchement), jamais un segment isolé. |
| Identité | Voir § 5 | | |

Un modèle chargé à la fois. Le CLI se termine après chaque réunion, donc la mémoire est rendue.

## 5. Identité des speakers (le cœur)

**Principe** : une base locale d'empreintes vocales (fingerprints) est ce qui transforme « speaker 1 / speaker 2 » en noms. Sans elle, la diarisation seule ne donne que des étiquettes anonymes par session. La base est la propriété de l'utilisateur, sur sa machine, jamais exportée.

- **Empreinte par personne et par canal** : `mic` (micro, proche ou salle) et `remote` (Opus/AGC de la visio), déduit de la piste, jamais choisi par l'utilisateur. Jusqu'à 20 exemplaires par canal, chacun avec la session et la voix d'origine pour pouvoir retirer l'apport d'une session. Score = moyenne des 3 meilleurs exemplaires du même canal. Si la personne n'a aucun exemplaire sur ce canal, l'autre canal sert de repli avec un seuil de 0,85 au lieu de 0,75. Raison : le décalage de canal fait tomber la similarité intra-personne dans la zone inter-personnes. La distinction `near`/`room` (avant 0.9) a été retirée : elle n'était pas utilisée à la comparaison et ses exemplaires sont fusionnés dans `mic` à la première lecture.
- **Décision** : seuil absolu **et** marge entre premier et deuxième candidat (~0,1). Démarrer prudent, calibrer par catégorie après 15-20 réunions corrigées.
- **Contrainte par réunion** : deux clusters ne sont pas la même personne → affectation hongroise clusters × candidats ; collision = proposer la fusion.
- **Calendrier en a priori**, jamais en filtre : bonus de score pour les participants de l'événement, moi toujours candidat. Sans événement : toute la base, seuil et marge plus stricts. Décision validée le 2026-10-23.
- **Inconnu persistant** : un cluster non résolu devient `speaker-xxxx`, réidentifié de réunion en réunion, nommable plus tard.
- **Enrôlement** : actif pour moi (30 s à l'installation) ; passif pour les autres par confirmation post-réunion, **uniquement pour les personnes ayant consenti** (§ 9).
- **Correction** : clic sur un segment → renommer le cluster → propagation + ajout des vecteurs dans la bonne catégorie.
- **Alias par personne** : chaque personne porte un nom d'affichage et un `alias` optionnel libre (par exemple un wikilink `[[person-<prenom>-<nom>]]`), que l'export recopie tel quel. L'app ne connaît pas la sémantique de l'alias.

## 6. Détection et déclenchement

- **Calendrier** : Google, Outlook/Microsoft 365 et Apple Calendar. Voie principale : **EventKit**, qui expose déjà tous les comptes ajoutés dans Réglages Système (Google, Exchange, iCloud, CalDAV) sans OAuth propre à l'app. Voie de secours si un compte n'est pas dans macOS : OAuth direct Google Calendar API et Microsoft Graph, en v2. Deux rôles. (1) **Mise en contexte** : titre, description, participants, pièces jointes et liens de l'événement alimentent le frontmatter et le JSON, pour qu'un consommateur aval puisse relier la session à ses propres entités (personnes, projets). (2) **A priori d'identité** (§ 5), jamais filtre. Lu dès le jalon 4. Emails à parser depuis `EKParticipant.url` (mailto) ou via Contacts ; lien visio à extraire de `url`, `location`, `notes` (pas de propriété dédiée). Rappel N minutes avant, dans l’alerte flottante (`CalendarReminders` sur `FloatingAlertCenter`), action « rejoindre et enregistrer ». `MeetingRules.dueReminders` (pur) dit quels rappels sont dus, de leur heure jusqu’à une minute après le début ; `CalendarIntegration` les montre à chaque rafraîchissement, toutes les 30 s et à chaque changement du calendrier, donc jusqu’à 30 s après leur heure ; tant que les rappels sont actifs, une activité `ProcessInfo` empêche App Nap de retarder ce rafraîchissement. Au premier lancement de cette version, `CalendarIntegration` retire les rappels programmés en notifications par les versions précédentes (`SettingKey.calendarLegacyRemindersCleared`). Un rappel ne s’affiche que si HWYD tourne.
- **Enregistrement en 1 clic** : depuis la barre de menus ou le raccourci, la session démarre immédiatement (sans événement : le dernier type choisi, `exchange` par défaut, titre horodaté, renommable). Une notification propose d'ouvrir le **notepad de session** : une fenêtre flottante légère, ouverte à la demande, qui reste au-dessus de toutes les applications (tous les bureaux, plein écran compris) jusqu’à ce que l’utilisateur la ferme, et où l'utilisateur tape des notes pendant la capture. Chaque note est horodatée sur l'horloge de la session, ce qui permet de la replacer dans le transcript. Le notepad est le même pour toutes les sortes de sessions. En option (Réglages › Général › Pastille d'enregistrement), une **pastille flottante** reste au-dessus de toutes les applications pendant la capture : durée, niveaux micro et système, pause, reprise, notes et fin de session en deux clics, disposée à l'horizontale ou à la verticale et déplaçable par tout ce qui n'est pas un bouton, toujours entièrement à l'écran. C'est un `NSPanel` non activant, qui ne prend pas le focus de la visio.
- **Sans calendrier** : objets process Core Audio (macOS 14+) : `kAudioProcessPropertyIsRunningInput/Output` + bundle ID (Chrome helper, Slack, Gather). Slack qui prend le micro = Huddle. Meet ou Gather dans un onglet : URL de l'onglet actif via Automation sur Chrome/Safari (`meet.google.com`, `app.gather.town`). Le critère « app au premier plan » est écarté, Meet est souvent en arrière-plan ; `DeviceIsRunningSomewhere` est global et peu fiable en Bluetooth.
- **Fin de réunion** : entrée et sortie du process de visio inactives depuis > 60 s. **[spike]** : le mute Meet libère-t-il le micro ?
- **Salle** : aucun signal fiable. Événement sans lien visio + raccourci clavier.
- Jamais de démarrage silencieux : indicateur visible.

## 7. Sortie

`meeting-YYYY-MM-DD-<slug>.md` :

```markdown
---
type: Session            # type neutre ; un consommateur peut le re-projeter
date: 2026-10-23
source: hwyd://session/<uuid>
session_kind: voice-memo | exchange | meeting
participants:         # uniquement les identités confirmées
  - name: Jérôme Noel
    alias: "[[person-jerome-noel]]"   # alias libre défini dans l'app, recopié tel quel
  - name: Antoine Lépée
    alias: "[[person-antoine-lepee]]"
app: meet | gather | slack-huddle | in-person | unknown
consent_announced: true
---

# <Titre calendrier> — 23 octobre 2026

## Notes
- [00:03:10] à relancer sur le budget Q1
- [00:12:45] décision : on garde Pyannote

## Transcript
**[00:00:12] Antoine** : ...
**[00:00:41] Jérôme Noel** : ...
**[00:01:03] speaker-a3f2 (inconnu)** : ...
```

`<même nom>.json` : segments, piste d'origine, speaker ids, identités devinées avec score. **Jamais de vecteurs d'embedding dans l'export.**

**Contrat d'exposition** :
- Un dossier de sortie configurable, structure plate `YYYY/` ou plate, au choix. Écriture atomique (fichier temporaire puis rename) pour qu'un watcher ne lise jamais un fichier partiel.
- Un fichier `index.jsonl` append-only (une ligne par session : id, date, kind, titre, chemin) pour l'énumération sans parcours du dossier.
- Le schéma du frontmatter et du JSON est versionné (`hwyd_schema: 1`) et documenté dans `docs/output-format.md`.
- Plus tard, si besoin : CLI `hwyd export --since` et serveur MCP minimal (list, get, search). Les fichiers restent la source de vérité.

## 8. Micro virtuel (v2)

Idée retenue : le micro virtuel n'est **pas** en tête de pipeline. La capture, la transcription et la diarisation travaillent sur l'audio brut. En parallèle, une branche de sortie prend le micro, lui applique l'isolation de voix (ou un autre traitement), et le pousse vers un device de sortie virtuel que Meet, Gather ou Slack peuvent sélectionner comme micro. Implémentation : AudioServerPlugIn (driver utilisateur, pas d'extension noyau) ou DriverKit ; signature et notarisation obligatoires. Hors v1.

## 9. Consentement et données (France, cadre professionnel)

Le risque principal est le RGPD, pas l'article 226-1 : des empreintes vocales qui identifient une personne sont des **données biométriques (art. 9)**, consentement explicite requis, et une app perso utilisée au travail n'a pas l'exemption domestique. L'article L.1222-4 du Code du travail impose l'information préalable des salariés. Le rapport hiérarchique fragilise le consentement des personnes qui me reportent.

- Empreinte persistante uniquement avec consentement ; liste d'opposition (jamais d'enrôlement, sortie « Participant N »).
- Effacement par personne : purge des vecteurs, anonymisation de l'historique.
- Annonce en début de réunion, consignée (`consent_announced`).
- Exclusion de réunions par mots-clés du titre (aucun par défaut), pour les 1:1 RH, entretiens annuels ou sujets médicaux par exemple.
- Audio brut supprimé après 7-30 jours, chiffré au repos. Aujourd'hui : effacement après un délai réglable (30 jours par défaut, voir [modèle de données](data-model.md) § 6), ou à la demande ; pas de chiffrement applicatif (§ 15).
- Dire aux participants que les transcripts sont lus par des agents LLM cloud ; vérifier la politique IT Evaneos.
- À faire valider par le DPO avant usage avec des collègues. Sources juridiques secondaires (cabinets), pas la CNIL : à compléter.

## 10. Jalons

1. **Spike capture** : tap global + micro brut dans un aggregate device, tranches CAF, test Meet, Gather, Huddle, salle, AirPods en cours de route.
2. **Corpus et harnais d'évaluation** : 5-8 réunions réelles avec consentement, ~10 min annotées chacune (salle, hybride, visio pure, AirPods, changement de device). Scripts DER, WER, précision d'identification. Sans ça, le choix de modèles est une impression.
3. **Benchmark des modèles** sur le corpus (décision validée le 2026-10-23) : Pyannote community-1 vs Nemotron 3 vs Pyannote 3.1 allégé (WHO si licence acceptée), SpeechAnalyzer vs Parakeet v3, rejet d'écho post-hoc. Décision de stack.
4. **Pipeline bout en bout** (CLI) sans identité : transcript Speaker N + métadonnées calendrier dans le dossier de sortie.
5. **Identité** : enrôlement, catégories de canal, matching, UI de correction, consentement et effacement.
6. **Notifications calendrier, détection sans calendrier.**
7. **Rétention, chiffrement, packaging** (signature, notarisation, Login Item).

## 11. Stack applicative

**Choix : Swift natif de bout en bout.** Toutes les briques critiques sont des API Apple ou des SDK Swift (Core Audio taps, AVAudioEngine, SpeechAnalyzer, CoreML, FluidAudio, EventKit, UserNotifications, Foundation Models). Rust/Tauri (voie Anarlog) obligerait à écrire des bindings pour chacune ; Electron ajouterait un runtime pour rien. Le développeur a déjà livré une app barre de menus SwiftUI.

| Couche | Choix | Pourquoi |
|---|---|---|
| UI | SwiftUI, `MenuBarExtra`, fenêtres auxiliaires (notepad flottant, relecture) | Natif, léger, déjà maîtrisé |
| Concurrence | Swift 6 strict concurrency, actors pour capture et store (`CoreAudioCapture` et `SessionStore` sont des actors, § 11) | Sécurité des accès audio/DB |
| Store | SQLite via **GRDB** (migrations, FTS5 pour la recherche plein texte des transcripts) | Même choix qu'Anarlog, robuste, requêtable par le serveur MCP |
| Fichiers | Dossier de données app (`~/Library/Application Support/HWYD`) + dossier d'export Markdown configurable. `~/Library/Application Support/HWYD/Agents` garde à part la copie HWYD de l'adaptateur ACP de Claude (`ClaudeAgentAdapter`), hors du dossier de données. `SessionFiles` (HWYDCore) recense les fichiers d'une session hors SQLite : son dossier audio (`DataDirectoryAudio.relativeFolder`, `audio/<id>/`), ses images de notes (`NoteImageFiles.relativeFolder`, `notes/<id>/`), `cache/summaries/<ID>/`, ses enveloppes dans `DataDirectoryAudio.waveformFolder` (`cache/waveforms/<chunk>-<bins>.json`), `jobs/<uuid>/` et `jobs/voice-<uuid>/` dont la requête nomme la session. `RecordingRepository.remove` refuse une session en cours d'enregistrement, supprime la ligne puis ces fichiers et rend leur bilan dans `RecordingRemoval.files` ; un échec est signalé, et `SessionLibrary.load` le reprend au lancement par `removeOrphanFiles`, en tâche de fond une fois la bibliothèque prête, hors de l'acteur du store : seulement si la racine de composition l'active, si `pipeline.lock` est libre et la bibliothèque non vide. Il ne prend jamais `capture.lock`, une capture peut donc démarrer pendant le balayage ; il garde toute entrée écrite depuis moins d'une heure, car le dossier d'une capture qui démarre précède sa ligne SQLite. Jamais hors du dossier de données, jamais à travers un lien symbolique | Séparation état interne / contrat public ; aucune session sans son audio, aucun audio sans session |
| Audio | Core Audio taps, AVAudioEngine, fichiers CAF par tranches | § 3 |
| Modèles audio | SpeechAnalyzer, FluidAudio (Pyannote, WeSpeaker), Nemotron 3 en challenger | § 4 |
| Pipeline | Exécutable CLI embarqué `hwyd-pipeline` (SwiftPM, cible séparée) | Isolation mémoire, retraitement, tests |
| Empreintes | SQLite pour les métadonnées, vecteurs chiffrés dans le trousseau (comme Anarlog) | Données biométriques |
| LLM | Agent ACP choisi par l'utilisateur, derrière le port `Summarizer` (§ 12) | Opt-in, interchangeable |
| MCP | Exécutable `hwyd-mcp` (SwiftPM, SDK officiel `modelcontextprotocol/swift-sdk`, transport stdio) | § 13 |
| Packaging | Xcode, signature Developer ID, notarisation, Sparkle pour les mises à jour, Login Item | Comme No Bleeding Eyes |
| Tests | XCTest sur le pipeline avec le corpus annoté (DER/WER/identité), snapshots SwiftUI | Jalon 2 |

Structure : un workspace SwiftPM avec un package `HWYDCore` (modèle de données, store, pipeline, providers) partagé par trois cibles : l'app, `hwyd-pipeline`, `hwyd-mcp`.

### Modèle de données : l'enregistrement

Un enregistrement (`Recording`) porte quatre artefacts, chacun avec son cycle de vie :

| Artefact | Contenu | Rétention | Produit par |
|---|---|---|---|
| **Audio** | pistes micro et système, CAF | Cible : **X heures** configurable (défaut 72 h), purge automatique, suppression immédiate possible ; purge différée tant que le pipeline n'a pas fini. Aujourd'hui : réglage en jours (1, 7, 30, 90 ou jamais ; 30 par défaut), passage au lancement puis horaire, effacement à la demande ; transcript, notes, synthèse et forme d'onde restent (§ 15) | capture |
| **Transcript** | segments (début, fin, piste, speaker, texte, confiance), speakers résolus ou `speaker-xxxx` | permanent, versionné à chaque correction ou retraitement | pipeline |
| **Summary** | synthèse, action items, décisions ; avec provenance (agent, version du prompt, date) | permanent, régénérable | agent ACP (opt-in) |
| **Notes** | notes manuelles, horodatées sur l'horloge de session, éditables après coup (fenêtre à la manière de Notion : titre, notes libres, transcript dépliable) | permanent | utilisateur |

Plus les métadonnées : `kind`, titre, date, durée, événement calendrier lié, participants (confirmés / devinés avec score), `consent_announced`.

### Settings and helper paths

Two stores hold settings, each behind typed accessors; no caller spells a key.

- **Preferences** go through the `SettingsStore` port (`Packages/HWYDCore/Sources/HWYDCore/Settings.swift`). Every key is declared once as a `SettingKey<Value>` with its type and default, under the UserDefaults name earlier versions wrote, so an update keeps the user's choices. Adapters: `UserDefaultsSettings` for the installed app, `InMemorySettings` for previews, tests and synthetic checks, `VolatileSettings(over:)` for the examples (reads another store, keeps changes in memory). `AppModel` and `CalendarIntegration` read and write only the store the composition root gives them (§ Composition root); a model built for a preview or another data directory gets an in-memory store and never reads the user's preferences.
- **Integration settings**, read by `hwyd-mcp` without the app, stay in SQLite (`integration_settings`). `SessionStore.exportDirectory()` and its setter are the only access; its key is named in `IntegrationSetting`. The app and the export publisher use it.

`SummarySettings` (HWYDCore) holds the summary preferences shown in the app, loads and saves them through the `SettingsStore`, runs the upgrade from the removed providers (`SummaryProviderMigration`, see [summary-workflow.md](summary-workflow.md)), and produces the `SummaryConfiguration` given to `SummarizerFactory` (§ 12). It finds installed ACP agents through the `AgentDiscovery` port: `LoginShellAgentDiscovery` (app, `zsh -lc` on the user's shell `PATH` from `UserShellPath`, see [summary-workflow.md](summary-workflow.md)) for the installed app, `FixedAgentDiscovery` for previews and tests.

### Agent access

Agents that read HWYD's sessions sit behind the `AgentAccess` protocol (`AgentAccess.swift`): each integration finds out its own `AgentAccessState` (agent missing, unsupported location, available, granted, disabled) and gives access its own way; `AppModel` only reads the states (on screen and whenever the app becomes active) and asks for a grant. `ClaudeDesktopAccess` opens the `hwyd.mcpb` of the running app in Claude Desktop, and finds the installed extension by reading the manifests under `~/Library/Application Support/Claude/Claude Extensions/` (name `hwyd`, author « Antoine Lépée ») and `isEnabled` in `Claude Extensions Settings/<id>.json`, leniently, since these are Desktop's own files. It only offers access when HWYD runs from /Applications, where the extension's command points (a debug build can pretend to with `HWYD_DEV_AGENT_ACCESS_AS_INSTALLED`, see CONTRIBUTING.md). `CLIAgentAccess` configures Claude Code (user scope), Codex and Gemini CLI (user scope) with their own tool (`<tool> mcp add|remove`), never by editing their files, through the `AgentCommands` port (`LoginShellCommands`: the user's `PATH` from `UserShellPath`, no shell). It reads HWYD's entry from `~/.claude.json`, `codex mcp get hwyd --json` or `~/.gemini/settings.json`: an entry with another command or with arguments (`--read-only` from earlier versions) is `outdated`, and giving access again removes then adds it. The command is the running app's `hwyd-mcp`, so it is refused from a translocated or missing app. The composition root gives the installed app `ClaudeDesktopAccess` and the three `CLIAgentAccess`; previews, snapshots and checks get `FixedAgentAccess`, which reads and opens nothing.

`HelperLocator` (HWYDCore) is the only place that knows where `hwyd-pipeline` and `hwyd-mcp` live. The app builds it once from its bundle (`HelperLocator.app`) and hands it to the pipeline adapters (below) and the summarizer environment.

The upgrade deletes the removed hosted providers' API keys through the `SecretVault` the composition root gives (§ Audio paths and secrets).

### Pipeline ports

The app reaches `hwyd-pipeline` through three ports declared in HWYDCore, each with an in-memory double used by unit tests and by the `--ui-test` check:

| Port | Operations | App adapter | Double |
|---|---|---|---|
| `TranscriptionService` (`TranscriptionService.swift`) | `transcribe(TranscriptionRequest) -> TranscriptionResult` | `HelperTranscriptionService` | `InMemoryTranscriptionService` |
| `VoiceMemory` (`VoiceMemory.swift`) | `enroll`, `identify`, `forget(person)`, `forget(person, source)`, `sources(person)` | `HelperVoiceMemory` | `InMemoryVoiceMemory` |
| `SpeechModelCatalog` (`SpeechModelCatalog.swift`) | `locales()`, `install(locale)`, `diarizerReady()`, `installDiarizer()` | `HelperSpeechModelCatalog` | `InMemorySpeechModelCatalog` |

The adapters (`Sources/HWYDApp/HelperPipeline.swift`) are the only code that knows the helper's commands, the job folders under `<store>/jobs`, `request.json` and `result.json`; `PipelineRunner` starts the process for them and nothing else calls it. Cancelling the calling task stops the helper. The transcription job folder is removed once its result is read and kept after a failure, with its log. While it runs, `hwyd-pipeline transcribe` writes `progress.json` beside the result (`TranscriptionProgress`: `cleanup`, `transcription` with the share of the session's audio read, weighted by chunk duration, `voices`); `HelperTranscriptionService` reads it at each 200 ms turn of `PipelineRunner` and hands it to the `progress` callback of `TranscriptionService.transcribe`. `AppModel` keeps the last step per session, the transcriptions cancelled or failed in this run of the app, and the transcripts made since the user last left the session; `PostRecordingGuide` (HWYDCore, pure) turns them, with the session and the queue, into the guide shown under the player, and `AppModel.sessionMark` into the sidebar mark. No voice vector crosses `VoiceMemory`: the helper alone reads voice prints (`VoicePrints` over its `SecretVault`), and its results carry matches and contributions only.

- **Requests.** `TranscriptionRequest(session:language:diarize:locales:)` builds a session's request: the language chosen for this run, else the session's, else French for sessions recorded before the choice existed; with automatic detection, the candidates, fallback and installable languages come from the catalog's `locales()`, as the helper resolves them.
- **Voice post-processing.** With `diarize`, the helper runs `VoiceProcessingStage` after diarization and alignment. The rules are `VoicePostProcessor` in HWYDCore; the result carries their decisions (`Speaker.automatic`, `absorbedSpeakers`, `splitProposals`, `voiceProcessingEngine`) and `Recording.applyTranscription` stores them. The embeddings they use never leave the helper's memory. See [voice-post-processing.md](voice-post-processing.md).
- **Readiness.** `diarizerReady()` reads the models on disk (`hwyd-pipeline diarizer-status <store>` checks every file the offline diarizer loads). The app no longer infers it from a preference or the transcript history.
- **Voice identity.** `Recording.linkSpeaker(_:to:)` is the one mutation that confirms a voice as a person (name validation; an opposed person can be linked, since opposition stops recognition and enrollment, not naming); the voice tiles, the end of an enrollment and the MCP rename (`SessionStore.mutate`) all use it. It reads and writes no voice print. `EnrollVoice` (`EnrollVoice.swift`) is the only path to a print: `EnrollVoice.person(named:for:among:)` validates the name, finds the person and refuses an opposed one; running it records the user's request on the person through the `VoicePeople` port (`SessionStore`, or `InMemoryVoicePeople`), then calls `VoiceMemory.enroll`. `Recording.applyEnrollment` and `proposeIdentities` apply its outcome. Only the naming sheet requests `EnrollVoice`, after `linkSpeaker`, unless the user chose to name without memorizing; regrouping, splitting, post-processing and the MCP rename never do.

Known gap, for later steps: `PipelineRunner` polls the helper process every 200 ms; the transcription reports its step through a file it polls, not a stream.

### Heavy work

`WorkCoordinator` (`Packages/HWYDCore/Sources/HWYDCore/WorkCoordinator.swift`), an actor, owns work exclusivity on three lanes (`WorkJob.Lane`):

- **Heavy lane.** Transcription, voice recognition and enrollment, model installs and summaries run one at a time, in the order asked, since they share the CPU, the Neural Engine, the helper's lock and the transcript they read.
- **Voice print lane.** Forgetting a print, opposing recognition, withdrawing one session's samples and lifting an opposition (`WorkJob.voicePrint(person:change:)`) are quick writes. They run one at a time on their own lane, beside a transcription or a summary, so an erasure never waits for a long job. They never run with a voice job (`WorkJob.conflicts(with:)`): one that arrives during an enrollment or a recognition waits for it, then goes before any voice job still waiting.
- **Background lane.** Audio compaction (`WorkJob.audioCompaction`, `AppModel.compactAudio`) re-encodes older sealed PCM chunks one at a time and takes `pipeline.lock` for each. It conflicts with every heavy job and comes last: it starts only while no heavy job runs or waits, and a heavy job asked while it runs cancels it, so it stops at its next chunk; the heavy job waits for that, then runs, and the compaction goes back in line and starts again once heavy work is over. `holdBackground()` / `releaseBackground()` (`AppModel.withBackgroundWorkHeld`) stop it the same way while the app takes the lock or removes a session's files itself: audio erasure, session deletion, trim and restore, and the purge of expired trims. Only a job that conflicts with it preempts it: a voice print change, which takes no store lock, does not. Its request goes through `AppModel.enqueue`, so `cancelProcessing()` at quit and a workspace switch (`use(_:)`) cancel it, and it checks that the store it compacts is still the one shown. It is kept out of `isBusy`, `availability`, `queued` and `busyChanges()` (`WorkSnapshot.background` names it), and a job queued behind it is not announced, so it never shows as processing in progress nor holds back an action. Reading the text of note images (`WorkJob.imageReading`) uses the same lane, one background job at a time, and takes no store lock.

- **Requests.** A trigger calls `request(job, run:)` and gets a `WorkDecision`: `accepted` (the job starts), `queued(behind:)` with the job it waits for, or `refused(WorkRefusal)` (the same job already requested, or a condition of the session or the mode). Busy work never refuses a job: every job waits its turn, so the end of a capture never loses a transcription and a voice the user asks to memorize during one is memorized after it. `AppModel` says every refusal in a notice, and says behind what a job the user asked for waits (a transcription shows its wait in the session instead): no trigger hits a silent guard.
- **Waiting jobs read late.** A job reads its session when it starts, not when it was asked: a waiting enrollment checks that the voice still bears the name it was given (`VoiceRequests.enroll(named:speakerID:session:library:)`, `VoiceOutcome.enrollmentSkipped` otherwise) and resolves the person as people are then, so an opposition recorded meanwhile refuses it. A recognition reads the session's voices as they are when it starts.
- **Overridden jobs.** Before a voice print change, `AppModel` cancels the enrollments it overrides (`cancel(where:)` returns what it cancelled): forgetting or opposing drops every enrollment of the person, running or waiting; withdrawing a session drops the enrollment of that person in that session. The user is told.
- **Availability.** `Availability<Reason>` is `ready`, `busy(WorkBusy)` or `unavailable(Reason)`. A service states its own conditions (`SummaryAvailability` is `Availability<SummaryUnavailability>`); `combined(with:)` adds the coordinator's `busy` (heavy lane only), and the service's own reason comes first. A control is disabled only when its work is `unavailable` (`canRequest`): `busy` means the request waits its turn. Views read `summaryAvailability` and `AppModel.work` instead of busy flags.
- **State.** `snapshots()` streams `WorkSnapshot` (running heavy job, running voice print change, waiting jobs, background work, growing `revision`); `AppModel.work` mirrors it, so views show what runs and what waits: the voice tiles of a session show « En attente… » with a cancel action while one of its voice jobs waits. `busyChanges()` streams only the flips of `isBusy`; `AppModel.isBusy` adds a running capture to it, and the updater and the library refresh read it instead of the whole model's changes. `idle()` returns once nothing runs or waits, background work included, and returns early when its task is cancelled. `cancel(where:)` stops a running job (it still runs its cleanup) and drops waiting ones.
- **Order.** `AppModel` runs trigger requests one after another (`enqueue`), so a cancel never overtakes the request it cancels; `AppModel.idle()` waits for those requests, then for the coordinator. App termination and the synthetic checks await it instead of polling.
- **Deletion.** A session with work running or waiting on it (transcription, summary, voice job) cannot be deleted; the user is told why.
- **Second line of defense.** `hwyd-pipeline` keeps its `flock` on `<store>/pipeline.lock` for transcription and the voice commands that run a model (`enroll-voice`, `identify-voices`, `probe-voice`; model installs take none). It only guards against a process the coordinator cannot see (a second app instance, a script); inside the app, the coordinator decides first.
- **Voice print lock.** Every read and write of the prints takes `<store>/voiceprints.lock`, waiting for it, and holds it only for that: the print changes and `voice-sources`, the write at the end of an enrollment, and the read of the exemplars at the start of a recognition, including the one that ends a transcription. A model run never holds it. A recognition drops, at its end, the people who opposed or lost their print meanwhile, and the app drops them again when it applies a transcription (`Recording.resolveProposals(among:)`, which also names the proposed voices).

- **Queue and restarts.** The waiting order lives in memory on purpose. Quitting cancels running and waiting work (the termination handler asks for it): a running transcription stops and is marked failed, with its retry (after a crash, the next launch marks it failed). A waiting one simply never started: its session keeps its audio and its « Transcrire » button. Persisting the queue would mean resuming heavy work unasked at launch, a new behavior, so it is not done.

Refusals are typed: `WorkRefusal` names `alreadyRequested`, `examples`, `noAudio`, `sessionNotFound`, `storeUnavailable` and `sessionInUse` (a deletion while work runs or waits on the session), and the presentation maps any refusal to a notice (`UserNotice.refusal`). A service that refuses every request in the current mode says so through its port's `refusal` (§ Composition root); `AppModel` asks it before queuing the job.

### Sessions and persistence

Sessions go through one port and one application service, both in HWYDCore.

| Part | Role | Adapters / doubles |
|---|---|---|
| `RecordingRepository` (`RecordingRepository.swift`) | `all`, `recording(id)`, `revisions`, `save` (optimistic: `StoreError.conflict` when another writer committed first, `StoreError.notFound` when the session was deleted since it was read, so a deleted session is never created again), `remove`, `recoverInterrupted`, `sequence` (grows with every commit, by any process), the export outbox (`pendingExports`, `acknowledgeExport`), and `removeOrphanFiles` (files of sessions deleted earlier; nil for an adapter without files) | `SessionStore` (GRDB, shared with `hwyd-mcp` and `hwyd-pipeline`), `InMemoryRecordingRepository` |
| `SessionLibrary` (`SessionLibrary.swift`, `@MainActor`, `@Observable`) | Working copies shown by the app and the rules for changing them | volatile library (previews, demo mode) |
| `ExportPublisher` (`ExportPublisher.swift`) | `publish(recording)`, `withdraw(id, revision)` | `FolderExportPublisher` (`SessionExporter` generations), `InMemoryExportPublisher` |

`Recording.committed(over:)` holds the commit rules both repositories apply: next revision, notes and summary versions, no summary provenance without a summary.

- **Edits.** `edit(id, mutation)` changes the working copy at once and saves it after 300 ms; `flush()` saves now. An edit made while a save is in flight stays in the working copy and is saved by the next turn. A save that meets another writer's commit reads it, rebases the pending edit on it (`Recording.merge(base:local:remote:)`, per `RecordingPart`) and tries again. A part both sides changed keeps the app's side; the other writer's revision stays in `ui_recording_versions`, and the user is told. A summary follows the transcript it was made from.
- **Other writers.** `hwyd-mcp` writes from another process. The library reads `sequence()` every 2 seconds (one row); when it moved, it compares `revisions()` with its own and decodes only the sessions that changed. Clean copies are replaced, copies with pending edits are rebased, sessions deleted elsewhere leave; pending edits leave with them and the user is told (`removedElsewhere`). The watch starts with the first load: when that load fails, its next tick reads every session again. SQLite offers no cross-process notification GRDB can observe, and `PRAGMA data_version` would still need the same poll, so the cheap check stays. It replaces the former 3-second poll that swapped the whole list and skipped while anything was unsaved or busy.
- **Results of work.** Transcription, voice recognition and enrollment, and summaries run on a copy. They apply their result with `apply(id, ifStillAt: transcriptVersion, where:)`: pending edits are saved, the stored session is merged, then the transcript version and the caller's own condition (the summary's input hash) decide. An outdated result, or one for a deleted session, throws `StaleResult` and changes nothing; each flow keeps its own message. Any other failure to read the stored session is thrown as is. A result that cannot be saved throws `UnsavedResult`: it stays a pending edit, and the save failure is the notice. When both sides changed the transcript, the merged one takes a transcript version neither side used, so work that read the other side is stale.
- **Publication.** Every commit of a sealed session and every deletion leaves an outbox entry in the same transaction. The library drains the outbox (`ExportOutbox.drain`) into the publisher of the moment after its own commits, after each commit it sees from another process, at load, and when a publication folder is chosen; `hwyd-mcp` drains it after its own write when a folder is set. A failing entry holds back only the later entries of its own session; the others are published, the failure is reported once and retried at the next drain. A one-off export to a folder the user picks uses the same `FolderExportPublisher`.
- **Readiness and changes.** `await library.ready` returns once the first load is done (launch actions from the calendar and `hwyd://` links wait on it). `changes` streams `LibraryChange` (saved, save failed, external, rebased, export deferred, removed elsewhere, files left by the launch sweep, sweep failed); `AppModel` turns failures and conflicts into notices.
- **Deletion.** `remove(id)` returns a `RecordingRemoval`: the removed session, and `files`, the `SessionFiles.Report` of what the repository removed or could not remove (nil for `InMemoryRecordingRepository`, which keeps no files). Both repositories refuse a session that is recording (`StoreError.capturing`); the library publishes the withdrawal itself. A failure to remove a file is reported, and the files stay until the next launch sweep.
- **Launch sweep.** A library built with `sweepsFiles` starts `fileSweep` after a successful load of a non-empty library: `removeOrphanFiles` runs in the background, holds no library operation and does not delay `ready`. It reports only what it could not remove (`filesLeft`, `fileSweepFailed`).

`AppModel` keeps the projection only: `recordings` and `hasUnsavedChanges` read the library of the workspace shown (the stored one, or a volatile one for the examples and previews). Work keeps the library it was requested in, so its result never lands in another one.

### Audio capture

Capture goes through one port and one application service, both in HWYDCore.

| Part | Role | Adapters / doubles |
|---|---|---|
| `AudioCapture` (`AudioCapture.swift`) | `start(session:continuing:microphone:)` (returns once audio flows; `CaptureContinuation` gives the timeline offset and first file sequence, `.start` for a new session; `microphone` is a device UID, nil for the system default input), `microphone` (`MicrophoneDevice` recorded), `microphones` (`MicrophoneList`: inputs and default input), `switchMicrophone(to:reason:)`, `pause`, `resume`, `stop -> CapturedAudio` (chunks, finalization error), `events`: `levels`, `speech`, `restarting`, `restarted(gap:)`, `microphonesChanged`, `microphoneOffered`, `microphoneLost`, `microphoneSwitched(_, reason:)`, `failed(CaptureFault)` | `CoreAudioCapture` (app), `SimulatedCapture` |
| `MicrophoneCatalog` (`Microphones.swift`, `@MainActor`) | The inputs before a capture starts, for the setup screen: `current`, `changes`. Listing never opens a device | `CoreAudioMicrophones` (app), `FixedMicrophones` |
| `CaptureSession` (`CaptureSession.swift`, `@MainActor`) | One capture at a time and its rules | |

- **Off the main thread.** `CoreAudioCapture` is an actor running on its own serial queue (custom executor). HAL calls, the 5 Hz check of levels and health, the microphone-claim poll and the stream restart (which can block for about a second) run there; the main thread only receives events. The realtime IOProc (`HWYDRealtime`) is unchanged: it copies into a ring, without allocation, disk write or blocking lock; `AudioWriter` drains the ring on its own queue.
- **Faults.** The adapter reports `CaptureFault` (`stalled`, `writer`, `restart`) once, then stops checking. The session reports `noMicrophone` when the microphone in use disappeared and no input is left. A device change is no longer a fault.
- **Chosen microphone.** The capture records a microphone by UID. `CoreAudioCapture` listens to `kAudioHardwarePropertyDevices`, the default input and output (`HAL.watchDevices`, property listeners on its own queue) and to `kAudioDevicePropertyDeviceIsAlive` on the microphone in use; a burst of notifications is checked once it settled (500 ms), and the microphone in use that stops being alive is checked at once. What a change means (report the list, lose the microphone, rebuild the tap, offer the new default input) is decided by `CaptureDevices` in HWYDCore, a pure type tested without hardware; `DeviceCheckGate` runs one check or rebuild at a time, so a notification that comes during a rebuild (the aggregate it creates, a headset changing mode) never interrupts it and only causes one more check after it. Lost buffers or a stalled stream look at the devices before failing: a microphone going away is a loss, and buffers its rings lost on the way are forgiven when they are detached. It reports, it does not decide: a new default input is `microphoneOffered`, a microphone that disappeared is `microphoneLost` (the stream stands still, framed by `restarting`), and the graph is rebuilt only when `CaptureSession` calls `switchMicrophone`. A rebuild stops and destroys the IOProcs and the aggregate, lets `AudioWriter` drain and release the old rings (`detach`), allocates new rings outside the realtime callback, builds the aggregate again in combined or split mode depending on the rates (a Bluetooth headset in call mode runs at 16 kHz), and gives the writer the new inputs (`attach`): same files, same chunk sequence, clocks anchored again, the gap left out of the timeline like a pause. If the new microphone does not start (8 s), the capture goes back to the previous one once, then reports `restart`. The wait for the first buffers (`AudioWait`) ends on its deadline only, or when the capture pauses or stops meanwhile; a graph that has not delivered yet is waited for again on resume, before the session clock runs. `microphoneSwitched` follows `restarted(gap:)`, so the boundary is dated on the corrected clock; a pause ends a restart in progress (`restarted(gap:)` first), and a lost microphone dates its gap from its last buffer. A change of the default output rebuilds the tap and the graph on the same microphone, silently, between `restarting` and `restarted(gap:)`: whether a global tap follows a new output on its own is not established (spike 1 of [microphone switch](microphone-switch.md)).
- **Microphone policy.** `CaptureSession` owns it: it publishes the inputs, the microphone in use and the pending `MicrophoneOffer` (a newer offer replaces it; it goes away when declined, when its device leaves or when the default input comes back to the microphone in use); `chooseMicrophone` (reason `user`) and `acceptOffer` (`accepted`) switch and, once the capture records it, remember the UID in the settings (`SettingKey.microphone`); a capture started or resumed without a choice records the remembered microphone when present (`AppModel` only asks, and reads `preferredMicrophone(in:)` for the setup screen); switches run one at a time, in the order asked; on `microphoneLost` it switches to the default input or any input left (`forced`) and tells the user through the notifier and `onForcedSwitch`, or stops with `noMicrophone` (interrupted, resumable). Each `microphoneSwitched` appends a `CaptureBoundary` with its reason and the microphone name; `Recording.microphone` names the first microphone. The app shows the offer in the capture screen and as an alert (`MicrophoneAlerts`, through `AlertChannel`, see **Alerts**), with « Basculer » and « Garder … »; closing it or not answering keeps the microphone. While the frontmost HWYD shows the offer, a notification goes to the Notification Center without a banner. The permission to notify is asked with the first notification, not with the microphone's.
- **Inactivity stop.** `AudioWriter` hands the 16 kHz mono samples it converted to `SpeechDetector` (app), which runs the macOS sound classifier (SoundAnalysis, `SNClassifySoundRequest` version 1, one analyzer per track) on its own queue; a 3 s window counts as speech when « speech », « whispering », « shout » or « yell » reaches 0.5. Nothing heard is stored. The 5 Hz check reports `speech` when windows with speech were added since the previous check. `CaptureSession` counts the recorded time without speech with `InactivityWatch` (pure, in HWYDCore): after `InactivityPolicy.silence` (5 min) it publishes an `InactivityPrompt` (« Vous avez fini ? », with the time it stops), withdrawn by speech, `keepRecording()` (« Pas encore »), a pause or the end of the capture; after `countdown` (2 min) more, it stops with `CaptureStop.inactivity(silence:)`. A pause is not counted, and a simulation is never watched. `SettingKey.inactivityStop` (on by default) turns it off, apart from the end-of-call question. The app shows the prompt in the capture screen with its countdown and as an alert (`InactivityAlerts`, « Pas encore » and « Arrêter »), and shows a notice when the capture stopped on its own.
- **End of a call.** The same question is asked when the call a capture records seems over. `AppModel` gives `CaptureSession.observe` what `ConversationDetector.looked` publishes: the readings of `AudioActivity` without the ignored applications and the dictation tools. During a capture the detector looks at the other applications whenever `followsCalls` is set (`SettingKey.endOfCallStop`, on by default), even when nothing is proposed. `ConversationEndWatch` (pure, in HWYDCore) follows the applications that held a call for `ConversationEndPolicy.settle` (8 s) during the capture: an application holds a call while it reads the microphone **and** plays audio (`AppAudioActivity.holdsCall`). A dictation tool, which reads the microphone and plays at most a short sound, is never followed, so a dictation during a meeting in a room never leads to the question. Once every followed application stopped doing either for `quiet` (60 s), the call seems over: a browser keeps playing after a meeting but releases the microphone, and a meeting app such as Meet keeps the microphone while muted. The capture then publishes an `InactivityPrompt` with `app`, the application that left last; after `countdown` (2 min) it stops with `CaptureStop.conversationEnded(app:)`. Speech withdraws the question and counts the time out of the call again (`heard(at:)`): people still talk. An application coming back withdraws it too; after « Pas encore », which only answers the question asked, nothing is asked until an application holds a call again and leaves it. One question stands at a time. A pause is not counted, a simulation is never watched, and `SettingKey.endOfCallStop` turns this question off on its own. Time passes on the capture's 5 Hz check, so the question does not depend on a new reading.
- **Call apps and the microphone.** A call app that uses macOS voice processing (FaceTime through `avconferenced`, Google Meet in Chrome, Safari or Firefox) changes what other apps receive from the microphone, in two ways measured on macOS 27 (see [capture diagnostics](capture-diagnostics.md)):
  - **Built-in microphone: format change.** While the call holds it, the built-in microphone exposes its raw capsules, three channels about 35 dB below the processed single channel it delivers otherwise. The realtime callback refuses buffers of another channel count, counted apart from broken frame sizes (ring reasons 0, more channels, and 4, fewer channels). `AudioWriter` reports them as `formatChanged` instead of failing, when no other loss occurred (`CaptureDrops.isFormatChange`), and writes what the rings already hold. The adapter builds the graph again on the same microphone (`rebuildForFormat`, framed by `restarting` and `restarted(gap:)`, no boundary, like an output change) only when the microphone now exposes another channel count than the graph's; otherwise the usual checks run and the stall watchdog stops a stream that delivers nothing usable. The gap starts at the last buffer written. A change during a wait for first buffers (start, resume, any rebuild) ends the wait (`AudioWait.Outcome.formatChanged`) and builds again. `FormatRebuildBudget` allows 4 such rebuilds within 10 s, then the session stops with a fault. `MicrophoneReading` decides how the microphone channels become one track: the first channel as before, or the average of the capsules raised by `capsuleGain` (+38 dB) and limited to full scale, only for the built-in microphone (`BuiltInMicrophoneDevice`) exposing more than one channel while another app reads input. A built-in line input or a stereo Intel microphone keeps its first channel. The gain is applied by the writer, outside the realtime callback, so the meters, the speech detector and the files get the corrected level. A capture that starts during a call is built on the capsules at once.
  - **External microphone: claim.** An external interface keeps its format, but a stream already running when the call starts keeps delivering it about 25 dB lower until it is stopped and started again. When another app starts reading audio input after the capture started (`MicrophoneClaimWatch`), the adapter restarts the microphone stream on the same graph, framed by `restarting` and `restarted(gap:)`. A rebuild resets the watch, so a format change does not cost a second restart.
- **Conversation proposals.** When no capture runs, HWYD proposes recording once another application has held a call (microphone and audio together, `AppAudioActivity.holdsCall`) for 8 s (`ConversationStartPolicy.settle`): an alert (`ConversationAlerts`, « Enregistrer », « Pas cette fois » and « Ignorer cette app »; « Enregistrer » records and leaves the window where it is, clicking the card records and shows the capture, closing it declines). It shows the way the user chose (see **Alerts**); a floating alert left unanswered counts as closed, which declines and lets another application be proposed. It never starts a capture on its own: accepting starts a session as the shortcut does. `AudioActivity` (port, HWYDCore) reports which applications read the microphone or play audio; `CoreAudioActivity` (app) reads Core Audio's process objects on a queue of its own and opens no device. Core Audio notifies the process list (`kAudioHardwarePropertyProcessObjectList`) and a process that starts or stops audio altogether (`kAudioProcessPropertyIsRunning`), but not one that releases the microphone while it keeps playing: `kAudioProcessPropertyIsRunningInput` and `IsRunningOutput` send nothing (measured with a probe, November 2026). The detector tells the adapter how much it needs (`AudioAttention`): `off` removes every listener, `changes` keeps the listeners only, `occasionally` adds a reading every 10 s (`AudioAttention.interval`) while an application only plays audio, since a playing process that opens the microphone was not measured to notify, and `closely` reads every 2 s while a call is followed, or held during a capture that follows calls; `occasionally` also applies while an application only reads the microphone, which may start playing unreported. Listener bursts are grouped over 250 ms. A helper process counts as the outermost `.app` that holds it (`ConversationApp.bundlePath`: Meet in Chrome is Google Chrome); an XPC service outside any `.app` (`ConversationApp.isService`) counts as the application the system holds responsible for it (`responsibility_get_pid_responsible_for_pid`, looked up at run time since it is not a public symbol: the WebKit service `com.apple.WebKit.GPU` that reads the microphone for Safari is Safari); any other process outside any `.app` never counts (command-line tool, even run from a terminal; system daemon; FaceTime, whose audio runs in `avconferenced`, responsible for itself). `ConversationStartWatch` (pure, the caller gives the time) holds the rules: one proposal per call, a call ends once its application has stopped holding the microphone and audio together for 60 s (`release`): a browser that releases the microphone and keeps playing after a meeting ends its call, and an application that releases the microphone on mute (Gather) ends it too; a conversation a capture covered is not proposed afterwards; one proposal at a time. `ConversationDetector` (`@MainActor`) feeds it the readings and publishes the `ConversationProposal`; `AppModel` turns it off among the examples and with `SettingKey.conversationDetection` (on by default). Off, the other applications are not looked at. « Ignorer cette app » adds the application's identifier to `SettingKey.ignoredConversationApps` (`AppModel.ignoreConversationApp`); `ConversationDetector.ignored` leaves these applications out of every reading, as it does for known dictation tools (`ConversationApp.isDictation`: Handy, Superwhisper, MacWhisper, Wispr Flow, VoiceInk, matched on the bundle identifier or the name), so they are neither proposed nor a reason to read again, and forgets their conversation at once. The settings list them with « Ne plus ignorer ». While meetings of the calendar are under way (`MeetingRules.inProgress`: from 5 min before their start to their end), the alert has buttons that record one of the first three meetings (`ConversationAnswer.offered`), each named by its identifier (`ConversationAnswer.recordAction`), or none (« Sans événement »); each answer names the proposal it was shown for, so an older one answers nothing; `ConversationAlerts` keeps the meetings of the shown proposal and reads the answer with `ConversationAnswer` (HWYDCore, pure). A click asks in HWYD which meeting to record among those under way at the click (`AppModel.proposedMeetings`, `ProposedMeetingView`); leaving the card records nothing. A chosen meeting starts the capture as the calendar does, without opening its link, even when it already has a session; one no longer under way is not recorded, and the choice is offered again. 
- **Alerts.** Every offer, reminder, question and notice the user answers from another app is a `UserAlert` (title, message, actions, the action a click and a close stand for), shown through `AlertPresenter`, which says nothing of how it shows. Two implementations: `NativeAlerts` posts macOS notifications through `SystemNotifications` (the one notification delegate, taken only by the instance that owns the system services), one category per alert carrying its actions, each notification carrying a token so that an answer to a replaced notification answers nothing; `FloatingAlertCenter` holds floating alerts and their timers on an injected clock (`SettingKey.floatingAlertSeconds`, `FloatingAlertLifetime`, 60 s by default, zero for until answered; an expired alert answers its close action), shown by `FloatingAlertPanel`, created only by the instance that owns the system services, in a non-activating `NSPanel` at the top center of the screen under the pointer, on every space and over full-screen apps, with `sharingType = .none` to ask macOS to leave it out of screen sharing (not honoured by every capture path); it never takes the focus from the call and needs no permission to notify. `AlertChannel` is the presenter every feature receives (`ConversationAlerts`, `CalendarReminders`, `InactivityAlerts`, `MicrophoneAlerts`): it forwards to the one chosen with `SettingKey.floatingAlerts` (off by default: notifications), so all alerts show the same way, and moves the alerts still shown when the choice changes.
- **Session rules.** `CaptureSession` owns the default title (`CaptureRequest.sessionTitle`), the session clock (recorded time: it stops while paused and skips stream restarts, like the audio timeline, so notes stay aligned), stop on fault (session interrupted, audio kept), stop on sleep (`systemWillSleep()`), and the end of capture: the session is sealed (interrupted after a fault or a finalization error), then, if it holds audio and is not a simulation, its transcription is requested through the `WorkCoordinator` and waits its turn; the notice says whether it starts or waits. `onEnd` reports every ending to the app, which shows the session's notes.
- **Resuming a session.** `CaptureSession.continueRecording` records into a session that ended (sealed or interrupted) less than 24 hours ago (`SessionResume.refusal`, which also refuses examples, a session recording, another capture, and a summary or voice job on the session; `AppModel` cancels a transcription of the session instead). `CaptureContinuation(after:)` places the new chunks at the later of the session's duration and the end of its audio, numbered one past the highest sequence of its chunks and of the files in its folder, so no file is written over; the clock starts at that offset. The session records a `CaptureBoundary` (offset, wall-clock time, reason `resumed`, microphone name from `AudioCapture.microphone`); every stop appends the new chunks and sets `endedAt`. Boundaries reset the offline echo canceller, whatever their reason (`resumed`, or `user`, `accepted`, `forced` for a microphone change). Descriptors (`NNNNNN.json`) carry absolute start frames, and `recoverInterrupted` keeps the chunks the session already held and adds the recovered ones (`AudioRecovery.merge`). The transcript is made again from the whole session. See [session resume](session-resume.md).
- **No microphone in synthetic modes.** The composition root gives each workspace its `CaptureSource`: `SimulatedCapture` for the examples and previews (snapshots, `--demo`, the UI checks), `CoreAudioCapture` only for the installed app's own store, a source that refuses with the reason when the store could not be opened, and one that refuses (« This model never opens the microphone. ») for the synthetic checks' stores. `--ui-test` checks every synthetic mode's environment. `--self-test` drives `AudioWriter` with synthetic buffers and opens no device, including a resumed capture (numbering, timeline, recovery) and a microphone switch from combined to split mode and back (one timeline, one numbering). The examples and checks list microphones from `FixedMicrophones`; only the installed app reads Core Audio's devices (`CoreAudioMicrophones`, on a queue of its own, never on the main thread), and `--ui-test` checks that no synthetic mode does. The same holds for the applications using the microphone: `CoreAudioActivity` for the installed app, `FixedAudioActivity` everywhere else.
- **Clocks.** The session clock takes its time from the environment (`AppEnvironment.clock`); snapshots set it by hand. `AppModel` runs one 200 ms timer while a capture runs (the clock shown) and another while something plays (the playhead), none otherwise.
- **Reveal.** Bringing the window forward is presentation: `stopCapture(reveal:)` reveals the notes after the stop it asked for; an ending the user did not ask for (sleep, inactivity, fault, sealing error) reveals them from `onEnd`. The shortcut stops without reveal.

### User notices

Flows tell the user what happened through the `UserNotifier` port (`Packages/HWYDCore/Sources/HWYDCore/UserNotifier.swift`), never by setting model state. A `UserNotice` carries a style (info, success, error), a message, its actions, and whether it waits for the user (`sticky`, or actions that are not `optional`). An action either names a `NavigationIntent` (a session tab, a session's language choice, the summary settings) or performs an effect its reporter owns, such as a retry or an undo.

- `ToastCenter` (app, `@Observable`) is the adapter: it shows notices as toasts, keeps at most four (transient ones leave first), replaces a repeated message, owns the dismissal timers and hover hold, and announces each message to VoiceOver. Navigation intents are handed to `AppModel.navigate(to:)`, which `hwyd://` links also use.
- `RecordingNotifier` (HWYDCore) keeps notices in memory for tests.

`AppModel`, `SummarySettings` and the view extensions report through the notifier they are given; the synthetic checks give a `RecordingNotifier` and read what was said. Work refusals and voice memory requests return typed results (`WorkRefusal`, `VoiceOutcome` from `VoiceRequests`, `EnrollmentRefusal`) that the presentation maps to notices (`UserNotice.refusal`, `.voice`, `.enrollmentRefused`, in `AppEnvironment.swift`) with unchanged texts. Known gap: transcription, summary and library notices are still worded in `AppModel`.

### Voice requests

`VoiceRequests` (`Packages/HWYDCore/Sources/HWYDCore/VoiceRequests.swift`) holds the app's voice memory use cases over the `VoicePeople` and `VoiceMemory` ports: enroll (through `EnrollVoice`), identify, read a person's sources, forget, oppose, withdraw one session's contribution, lift an opposition. What concerns a session goes through its `SessionLibrary` (an outdated result changes nothing). Each returns a `VoiceResult`: the `VoiceOutcome`, the people after the request, and the change to the person's contributions. `AppModel` requests the job from the `WorkCoordinator`, shows the result and words it through the presenter. Reading a person's sources is a quick read that waits for no job.

### Composition root

`AppRoot` (`Sources/HWYDApp/AppEnvironment.swift`) is the only code that reads the command line: `LaunchMode(arguments:)` (HWYDCore, tested) parses it once into `app(examples:)` (`--demo`), `snapshot`, `selfTest`, `uiTest`, `asrTest`, or `preview` (a synthetic flag without its folder). `App.swift` switches on it; links, the shortcut, the calendar and the updater follow it (only `app(examples: false)` takes the shortcut, follows the calendar and checks for updates; synthetic modes act on no link).

`AppEnvironment` is every adapter one `AppModel` uses: data directory, preferences, helper locator, toasts and notifier, `WorkCoordinator`, `AgentDiscovery`, the `SecretVault` for summary keys, calendar and network use (`usesSystem`), appearance, capture clock, and the user's `Workspace`. A `Workspace` is one set of sessions with what serves it: `SessionLibrary`, `SessionStore` (people, integration settings), its `AudioLocator` (playback, waveforms), `CaptureSource`, the three pipeline ports, a summarizer factory, the settings preference changes go to, and `isExamples` for presentation (banner, « Simulation »).

| Environment | Preferences | Sessions | Capture | Pipeline, voices, summary | Secrets; calendar, agents |
|---|---|---|---|---|---|
| `installed(examples:)` | `UserDefaultsSettings` | GRDB store in Application Support | `CoreAudioCapture` (refused when the store cannot open) | helper adapters | `KeychainVault`, helper on the keychain; yes |
| examples (`environment.examples()`) | `VolatileSettings` over the user's | `DemoContent`, volatile | `SimulatedCapture` | `ExamplePipeline`, `RefusingSummarizer` (refuse with `WorkRefusal.examples`; the summary tab still shows the configured summarizer) | the user's vault, only to show whether a key is stored; no |
| `preview(...)` (snapshots, synthetic modes' window) | in memory, seeded by the snapshot | examples, or given sessions shown as the user's | simulated (a snapshot holds its own) | `ExamplePipeline` | `InMemorySecretVault`; no |
| `synthetic(directory:...)` (`--ui-test`, `--asr-test`) | in memory, or one the check gives | GRDB store in the check's folder | refused | helper on that folder, or doubles the check gives | `InMemorySecretVault`, helper on memory (`HelperSecrets.memory`); no |

Demo stays a mode the user enters and leaves: `enterDemo()` shows `environment.examples()`, `leaveDemo()` the user's workspace again (a simulated capture is discarded, the store loads, the calendar resumes). `AppModel` holds no mode flag: refusals come from the adapters (`refusal` on `TranscriptionService`, `VoiceMemory`, `SpeechModelCatalog`, `Summarizer`), persistence from the settings store, the microphone from the capture source. `isDemoMode` remains as a read-only presentation property, and switching workspaces sets `SummarySettings.isDemo` (no save, key change or network while the examples show). The recording shortcut is system-wide and saved to the user's preferences even while the examples show, as before.

The root also decides which library sweeps the files of deleted sessions at load (`sweepsFiles`): the installed app's own library, and a synthetic check's library on its own folder, never on the user's data folder. Volatile libraries (examples, previews, snapshots) hold no files.

Tests and snapshots inject doubles through the environment instead of setting model state: a summarizer factory, a `RecordingNotifier`, a coordinator they hold jobs on, a capture and a clock. The former seams are gone: `summarizerOverride`, the port-double initializer parameters, writable `work`, `SessionLibrary.show(_:)`, writable capture state, `ToastCenter.dismissAll()`.

Known gap: `SummarySettings.isDemo` is still a flag the model sets on a workspace switch, not a capability of the workspace.

### Helper composition root

`hwyd-pipeline` follows the same rule in its own process. `PipelineRoot` (`Sources/HWYDPipeline/PipelineEnvironment.swift`) builds one `PipelineEnvironment` from the process environment, and nothing else reads it. `main.swift` parses the arguments, takes the locks, reads and writes the job's JSON, and hands the adapters to the stages; it names no adapter.

| Type | Holds | Production choice (`PipelineEnvironment.launch`) |
|---|---|---|
| `PipelineEnvironment` | `recognizer` (`SpeechRecognizing`), `speechModels`, `secrets` (`SecretVault`) | `AppleSpeechRecognizer`; the vault named by `HWYD_SECRET_VAULT` (`HelperSecrets`, § Audio paths and secrets) |
| `SpeechModels` | `locales`, `install(locale)`, `diagnostics`, as closures | `AppleSpeechRecognizer` |
| `VoiceModels` (`voiceModels(in: directory)`) | `diarizer` (`OfflineDiarizing`), `embedder` (`VoiceEmbedding`), `isInstalled`, `install`, over `<directory>/models/diarization` | `FluidDiarizer`, `FluidVoiceEmbedder`, `FluidModels` |
| `PipelineWorkspace` (`workspace(at: directory)`) | `directory`, `recordings` (`RecordingRepository`), `people` (`VoicePeople`), `audio` (`AudioLocator`), `prints` (`VoicePrints` over the environment's vault), `voices`, `versions` (the stored versions of a session, as a closure) | `SessionStore` for the first three, its `DataDirectoryAudio` |

- **Who opens the store.** `workspace(at:)` opens the `SessionStore` of the data directory: `transcribe`, `transcribe-calibration`, `echo-diagnostic`, `inspect` and the voice commands use it. `voice-processing` opens it read-only (`workspace(at:readOnly:)`): nothing is migrated or written. `diarizer-status` and `install-diarizer` only ask `voiceModels(in:)`, which opens no store, and `diagnose`, `languages` and `install-model` take no directory.
- **Stages.** A stage builds no adapter. `TranscriptionPipeline.run` takes the `AudioLocator` and the `SpeechRecognizing`; `DiarizationStage.run` the `AudioLocator` and the `OfflineDiarizing`, and returns the diarizer's embeddings attached to the voices; `VoiceProcessingStage.run` those embeddings, the `VoicePeople`, the `AudioLocator`, the `VoicePrints` (none for the diagnostic) and the data directory; `EchoCancellation.prepare` and `EchoStage.run` the `AudioLocator`; `VoiceStage.run` and `VoiceStage.identify` the `VoicePeople`, the `AudioLocator`, the `VoicePrints`, the `VoiceEmbedding` and the data directory, where `voiceprints.lock` and the job's working folder live.
- **Voice vectors.** `VoiceEmbedding` (`Sources/HWYDPipeline/VoiceModels.swift`) turns the clean speech of one voice into its vector. It is declared in the helper, not in HWYDCore: a vector goes from it to `VoicePrints` or to a comparison in `VoiceStage`, and into no file, job result or log. The embeddings a diarizer returns with its turns (`Diarization.windows`, in HWYDCore so a double can provide them) follow the same rule: `VoicePostProcessor` reads them in memory and keeps decisions only. `VoiceStage` gathers the samples and refuses a voice with less than 20 s of speech before the model is asked.
- **FluidAudio.** `FluidDiarizer`, `FluidVoiceEmbedder` and `FluidModels` are the only code that calls FluidAudio. Each sets its own offline mode: the two that run a model load it from disk only, `FluidModels.install` alone downloads.
- **Tests.** `Tests/HWYDPipelineTests` runs `DiarizationStage` over a scripted `OfflineDiarizing`, and `VoiceProcessingStage` and the voice commands over `InMemoryVoicePeople`, `InMemorySecretVault` and a fake `VoiceEmbedding`: enrollment, the consent check repeated after the model run, identification, sources and erasure, with no model, keychain or store.

Known gaps: the subcommands are one `switch` in `main.swift`, so the locks, the argument parsing and the JSON files are covered by the app's synthetic checks only, not by unit tests. `SpeechModels` and the model files of `VoiceModels` are closures over one call each, not ports. `DiarizationStage` still writes the FluidAudio engine label (`diarizationEngine`) itself, since `OfflineDiarizing` does not name its engine. `EchoCancellation` calls the bundled speexdsp (`HWYDEcho`) directly, without a port.

### Audio paths and secrets

Two more ports keep adapters from depending on the store, a data directory or the keychain.

| Port | Operations | Adapter | Double |
|---|---|---|---|
| `AudioLocator` (`AudioLocator.swift`) | `url(for: chunk)`, `sessionFolder(for: session)`, `waveformCache`, `captureLockFile` | `DataDirectoryAudio` (`SessionStore.audio`) | `TemporaryAudioLocator` |
| `SecretVault` (`SecretVault.swift`) | `read`, `contains`, `write`, `remove` of a `SecretItem` (service, account) | `KeychainVault` | `InMemorySecretVault` |
| `NoteImageStore` (`NoteImages.swift`) | `add(_:to:)` (re-encodes as PNG without metadata, at most 4096 px), `data(of:in:)` | `FolderNoteImageStore` (`notes/<session>/` in the data directory) | `InMemoryNoteImageStore` |
| `ImageTextReader` (`NoteImageText.swift`) | `read(_:)` returns `text`, `noText`, `failed` or `unavailable` | `VisionImageTextReader` (Vision, on device) behind `BoundedImageTextReader` | `FixedImageTextReader` |
| `NoteImageTextStore` (`NoteImageText.swift`) | `imageReadings(keeping:)`, `beginReading(_:in:)`, `finishReading(_:as:)` | `SessionStore` (`note_image_text`) | `InMemoryNoteImageTextStore` |

- **Audio.** `CoreAudioCapture(audio:)`, `SessionPlayback`, `WaveformReader`, `TranscriptionPipeline.run(_:audio:recognizer:)` and the helper's assembly, echo and diarization stages take an `AudioLocator`, not a store or a folder. The layout is unchanged (`audio/<session>/<chunk>.caf`, `cache/waveforms`, `capture.lock`), and `SessionFiles` takes the session folder and the waveform folder from `DataDirectoryAudio` instead of spelling them, so the store, `hwyd-pipeline`, `hwyd-mcp` and recovery keep reading the same files. The path rule moved with it: a chunk whose relative path leaves the data directory (`..`, an absolute path, a symbolic link to an existing file outside) is refused with `StoreError.invalidPath`. The examples and previews have no locator: they hold no audio.
- **Secrets.** `VoicePrints` (voice exemplars, service `dev.lepee.hwyd.voice.we-speaker-v1`, account `<person>.<channel>`, former `near` and `room` folded into `mic`) replaces the static `VoiceKeychain`. `SummaryProviderMigration` deletes the API keys earlier versions stored for hosted summary providers (service `dev.lepee.hwyd.summary-api-key`, one account per provider). `KeychainVault` writes generic passwords with the attributes every version used (not synchronized, `WhenUnlockedThisDeviceOnly`), so existing prints still resolve; a vault failure keeps each caller's message.
- **Window screenshots.** The recording pill asks the workspace for a single image. Only the installed user's workspace opens the macOS picker. Demo and synthetic workspaces supply a fictional slide. The app timestamps the image on the session clock when the frame arrives, before encoding it off the main actor. Stopping the session cancels any pending selection.
- **Note images.** `AppEnvironment.installed` gives `FolderNoteImageStore` to the user's store; the examples, previews and synthetic checks get `InMemoryNoteImageStore`, so they write no image. A note entry holds a `NoteImage` (id, width, height), never the bytes, and nothing goes to SQLite. Deleting a session and the orphan sweep remove `notes/<session>/`; removing an image from the notes keeps its file, since earlier note versions reference it.

#### Text of note images

`NoteImageTexts` (HWYDCore, one per workspace) owns the text displayed in the note images: what is read, what is left, and the lookups the library search, the summary and the copy action use. It is the only caller of the reader. Examples and previews read nothing; synthetic checks inject a fixed reader.

- **Reader.** `VisionImageTextReader` uses `RecognizeDocumentsRequest`: on this Mac, without permission, network or download by HWYD, French and English first with automatic language detection. Vision scales a large picture down, so an image over 1,600 px on a side is also read in overlapping parts, and the lines the whole reading missed are added. The reader owns its availability: `unavailable` counts no attempt. `BoundedImageTextReader` runs one reading at a time and gives up after 120 seconds, a wide limit because macOS can take tens of seconds to prepare its model the first time. The recognized text is never logged.
- **When.** `AppModel.requestImageReading()` asks for the `.imageReading` background job at launch, after each committed change of the library and at the end of a recording. The job never starts during a recording, reads one image at a time at utility priority, checks between images that no recording started (`NoteImageTexts.isPaused`), and leaves at once when other work preempts it. Nothing shows it as work in progress. Images of earlier sessions go through the same pass: the state of each image is stored, so it resumes where it stopped.
- **Before a summary.** The summary run first reads the images of its own session that are still unread (`readTexts(of:)`), and goes on without the ones it cannot read. During a recording it reads none and uses the texts it has.
- **Failures.** An attempt is counted before the reading starts, so an image that would stop the app is not tried forever. A failed image is tried again at the next launch, three times in all.
- **Apart from the session.** The text is derived data in a table of its own ([data model](data-model.md) § 5). It changes no revision, note version, history, export or summary input hash, so it makes no summary stale, starts no automatic summary and cannot conflict with an edit.
- **Who gets the keychain.** `AppEnvironment.installed` gives `KeychainVault` to `SummarySettings`, for the upgrade only; every other environment gives an `InMemorySecretVault`. `hwyd-pipeline` picks its vault from `HWYD_SECRET_VAULT` in its composition root (`PipelineEnvironment.launch`), which `PipelineRunner` sets from `HelperLocator.secrets`: `keychain` for the installed app (and the default for a helper started by hand, as `scripts/test-voice-memory.sh` does on purpose), `memory` for the synthetic checks' helper. `--ui-test` checks every synthetic environment's vault. Voice prints never leave the vault: no export, SQLite row, job file or log carries one.

### Ports after the refactor

| Concern | Port (HWYDCore) | Production adapter | Double | Step |
|---|---|---|---|---|
| Summary | `Summarizer` | `AgentSummarizer` | fixture summarizers, `UnavailableSummarizer`, `RefusingSummarizer` | 0 |
| Preferences | `SettingsStore` | `UserDefaultsSettings` | `InMemorySettings`, `VolatileSettings` | 1 |
| Agent detection | `AgentDiscovery` | `LoginShellAgentDiscovery` (app) | `FixedAgentDiscovery` | 1 |
| Notices | `UserNotifier` | `ToastCenter` (app) | `RecordingNotifier` | 2 |
| Pipeline | `TranscriptionService`, `VoiceMemory`, `SpeechModelCatalog` | `Helper…` adapters (app) | `InMemory…`, `ExamplePipeline` | 3 |
| Voice people | `VoicePeople` | `SessionStore` | `InMemoryVoicePeople` | 3 |
| Heavy work | none (service: `WorkCoordinator`) | | | 4 |
| Sessions | `RecordingRepository`, `ExportPublisher` | `SessionStore`, `FolderExportPublisher` | `InMemoryRecordingRepository`, `InMemoryExportPublisher` | 5 |
| Capture | `AudioCapture` | `CoreAudioCapture` (app) | `SimulatedCapture` | 6 |
| Composition | none (`AppRoot`, `AppEnvironment`, `Workspace`, `LaunchMode`) | | | 7 |
| Audio paths | `AudioLocator` | `DataDirectoryAudio` | `TemporaryAudioLocator` | 8 |
| Secrets | `SecretVault` | `KeychainVault` | `InMemorySecretVault` | 8 |
| Helper internals | `SpeechRecognizing`, `OfflineDiarizing`; `VoiceEmbedding` (declared in the helper) | `AppleSpeechRecognizer`, `FluidDiarizer` (helper), `FluidVoiceEmbedder` (helper) | test fakes | before; `VoiceEmbedding` with the helper's root |
| Helper composition | none (`PipelineRoot`, `PipelineEnvironment`, `PipelineWorkspace`) | | | after 8 |

### Later: splitting HWYDCore

HWYDCore stays one target. Its imports show what a later split would separate (state after step 8):

| Framework | Files |
|---|---|
| GRDB | `SessionStore.swift`, `IntegrationStore.swift` |
| Security | `SecretVault.swift` (only `KeychainVault`) |
| Speech, AVFoundation | `Transcription.swift` (`AppleSpeechRecognizer` next to `TranscriptionPipeline`) |
| AVFoundation | `AudioRecovery.swift` |
| `Process` | `AgentSummary.swift` (`ACPSummaryAgent` starts the agent) |

- **`HWYDDomain`** (Foundation, CryptoKit, NaturalLanguage, Combine/Observation): the model (`Recording`, transcript editing, voice review, `RecordingMerge`), the rules (`EnrollVoice`, `VoiceResolver`, `SpeakerAlignment`, `SpeechLanguage`, echo guard, export rendering), the application services (`SessionLibrary`, `WorkCoordinator`, `CaptureSession`, `VoiceRequests`, `SummarySettings`, `SummaryPipeline`, `TranscriptionPipeline`), every port of the table above with its in-memory double, `LaunchMode`, `HelperLocator`, `SummaryProviderMigration` and `VoicePrints` over the vault.
- **`HWYDAdapters`**: `SessionStore` and `IntegrationStore` (GRDB), `KeychainVault` (Security), `DataDirectoryAudio` and `AudioRecovery` (files, AVFoundation), `AppleSpeechRecognizer` (Speech), `ACPSummaryAgent` (`Process`), `FolderExportPublisher`.
- **Evidence for the split.** `hwyd-mcp` only reads sessions, yet it links Speech, AVFAudio, NaturalLanguage and Security (`otool -L`) and embeds `AppleSpeechRecognizer` and `ACPSummaryAgent`, because it imports the whole of HWYDCore. With the split, it would depend on `HWYDDomain` and the GRDB store only.

## 12. Traitements LLM (synthèse, action items)

Opt-in in the settings. HWYD does not call a language model itself: the summary is written by an ACP agent the user installed and signed in to (Claude Code, Claude Desktop, Codex, Mistral Vibe, Grok, Gemini CLI or any ACP command), which can read its own context. Rules: the agent submits a structured summary (JSON) through the restricted `hwyd-mcp`; HWYD validates its references and owners against the session; the prompt is versioned in the repository; nothing runs before an agent is chosen; the provenance is stored with the summary. See [summary-workflow.md](summary-workflow.md).

Earlier versions also offered a local OpenAI-compatible server (LM Studio, Ollama) and hosted APIs (Mistral, OpenAI, Anthropic, Gemini) through an `LLMProvider` protocol and a bounded multi-stage pipeline; an embedded MLX model was planned and never built. They were removed, and the upgrade turns off a summary that used them (`SummaryProviderMigration`).

### Summarizer contract

The app asks for a summary through one interface, `Summarizer` (`Packages/HWYDCore/Sources/HWYDCore/Summarizer.swift`): `availability` (`.ready` or `.unavailable(reason)`, with a localized reason) and `summarize(recording, progress:)`. Each implementation owns its own conditions and refuses to run, with `SummaryUnavailability`, when they are not met:

| Implementation | Ready when | Runs |
|---|---|---|
| `AgentSummarizer` | an agent command | `ACPSummaryAgent` with the bundled `hwyd-mcp` |
| `UnavailableSummarizer` | never (null object: summary turned off, or turned off by the upgrade from a removed provider) | nothing |

`SummarizerFactory.make(configuration, environment:)` is the only place that maps the settings (`SummaryConfiguration`, one `Equatable` value) to an implementation; `SummarizerEnvironment` carries the data directory, the `hwyd-mcp` path, the output language and the user's shell `PATH`. The composition root builds the factory for each workspace, and the examples wrap it in a `RefusingSummarizer`. Callers (the Generate button and the automatic trigger) keep only app policy: the summarizer's `refusal`, flush before the run, stale check, persistence and toasts; one job at a time is the `WorkCoordinator`'s (§ 11). They read `availability`, combined with the coordinator's `busy`, to disable the button and explain why, and never check the summarizer's conditions themselves.

**Automatic summary.** `AutomaticSummaryTrigger` (`Packages/HWYDCore/Sources/HWYDCore/AutomaticSummary.swift`) requests a session's summary on its own when the user turned on `SummarySettings.automatic` (stored with the date it was turned on). It checks only the session: ended since that date (a meeting recorded when it was turned on counts), ready (`Recording.isReadyForSummary`: not recording, transcript ready with heard speech, every kept voice named, confirmed or ignored, no summary yet), and unchanged for 10 seconds, so the undo offered after a voice correction stays usable. It never checks the agent: it calls `AppModel.requestSummary(id, automatic: true)`, which the summarizer's `availability` refuses silently (the line under the Generate button already says why) and which asks the `WorkCoordinator` to queue the job behind running work (`request(_:waits:run:)`) instead of refusing it. One request per transcript version; a run made stale by an edit may be requested again. Sessions found at launch are adopted as they are, like the queue, which is not resumed. `AppModel` creates it only for the user's workspace when it has a store (`AppEnvironment.user`): the examples, previews and snapshots never start one, and synthetic checks only with the setting turned on in their own preferences. A toast announces each run with a cancel action. Turning the setting off drops the automatic runs still waiting (`WorkCoordinator.dropQueued(where:)`), and a run checks the setting again when it starts.

**Stale summary.** Corrections (speakers, segments, voice review) and a new transcription keep the summary. Its provenance records the transcript version it was made from; `Recording.summaryIsStale` compares it with the current one. The summary tab then says the transcript changed (the main button regenerates it); exports and `hwyd-mcp` return the summary with status `stale`, the Markdown and PDF exports with a line saying so. Source references whose segments no longer exist are left out. Undoing a voice correction makes the summary current again.

Each implementation also states, through `disclosure` (`SummaryDisclosure`), where its draft is written and what leaves the Mac: the line under the summary controls and the explanation shown before a first summary. An agent says the draft comes from the user's agent; a summary turned off claims no location and says how to turn it on. The summary tab only displays these texts.

## 13. Serveur MCP

Exécutable `hwyd-mcp` en transport **stdio**, déclaré dans Claude Code ou Codex comme n'importe quel serveur local. Il lit le store SQLite et les fichiers en lecture seule ; l'app n'a pas besoin de tourner. Transport HTTP streamable en option plus tard (le support serveur dans le SDK Swift officiel est à vérifier).

Outils (v1) :
- `list_recordings(since, kind, participant, limit)`
- `get_recording(id, include: transcript | summary | notes | all)`
- `search(query)` : FTS5 sur transcripts, summaries et notes
- `get_participants()` : personnes connues avec leurs alias

No tool writes: agents retrieve context from past sessions, they never act on one. Naming voices stays in the app, and an agent's own notes belong in its own memory.

Ressources : `hwyd://recording/<id>/transcript.md`, `/summary.md`, `/notes.md`. L'export Markdown (§ 7) reste disponible en parallèle pour les consommateurs qui préfèrent les fichiers.

## 14. Risques

- Diarisation en salle insuffisante même après correction : repli = micro de conférence externe, ou précision moindre assumée en présentiel.
- Dérive d'horloge entre pistes si l'aggregate device n'est pas correctement configuré.
- Rejet d'écho post-hoc insuffisant en hybride avec haut-parleurs du Mac.
- Rupture du graphe audio au changement de device.
- Tap global qui capture musique et notifications : VAD optionnel sur la piste système.
- WHO : licence source-available, ping mensuel d'un serveur de licence, pas d'embeddings ni d'indice de nombre de speakers exposés.
- Fuite de données biométriques ou de contenu vers les agents : aucun vecteur exporté, transcripts documentés comme sortant vers un LLM.
- Dépendance à macOS 26 (SpeechAnalyzer) : acceptable pour un outil perso.
- Anarlog (ex-Hyprnote, open source MIT ; Char est désormais un autre produit de la même équipe) fait déjà des empreintes persistantes WeSpeaker ; le différenciant est la vocation general usage, les catégories de canal, la boucle de correction et un contrat de sortie Markdown ouvert à n'importe quel consommateur.

## 15. Current state and target

Status: the code after the port refactor (step 8 of the refactor stack, on top of 0.13.0). §§ 1 to 14 describe the intent. § 11 describes the application architecture in place: ports, services and the composition root, with the port table in « Ports after the refactor ». This section lists the executables, then the gaps between the intent and the code that are accepted for now. Nothing marked as a target is active.

### 15.1 Executables and targets

| Executable | SwiftPM target | Role |
|---|---|---|
| `How Was Your Day.app` | `HWYDApp` (+ `HWYDRealtime`, Sparkle) | UI, composition root (`AppRoot`, `AppEnvironment`), app adapters: `CoreAudioCapture`, `CoreAudioActivity`, the `Helper…` pipeline adapters, `ToastCenter`, `LoginShellAgentDiscovery` |
| `hwyd-pipeline` | `HWYDPipeline` (+ `HWYDEcho`, FluidAudio) | One-shot subcommands: `transcribe`, `languages`, `install-model`, `diarizer-status`, `install-diarizer`, voice commands (`enroll-voice`, `identify-voices`, `probe-voice`, `forget-voice`, `forget-voice-source`, `voice-sources`), `echo-diagnostic`, `voice-processing`, `inspect`, `diagnose`. One process per job: JSON request in, JSON result out, `pipeline.lock` held for transcription and the voice commands that run a model. Its own composition root (`PipelineRoot`, `PipelineEnvironment`) picks its adapters: `AppleSpeechRecognizer`, `FluidDiarizer`, `FluidVoiceEmbedder`, `SessionStore`, the vault of the voice prints |
| `hwyd-mcp` | `HWYDMCP` | MCP server over stdio (§ 13) |

`HWYDCore` is one target. It holds the domain, the application services, every port with its in-memory double, and a few adapters (GRDB store, `KeychainVault`, `DataDirectoryAudio`, `AppleSpeechRecognizer`, `ACPSummaryAgent`). Splitting it is a later step (§ 11, « Later: splitting HWYDCore »).

### 15.2 Application layer

SwiftUI views read `AppModel`, which keeps the published projection, turns user actions into requests and words most notices. The rules live in HWYDCore services (`SessionLibrary`, `CaptureSession`, `WorkCoordinator`, `VoiceRequests`, `EnrollVoice`, `SummarySettings`), which reach the outside only through ports. `AppEnvironment` picks every adapter once from the launch mode; no mode flag is tested in the use cases. A capability states its own availability, and a caller requests work and gets it accepted, queued or refused with a reason.

The helper is composed the same way: `PipelineEnvironment` picks its adapters once, and its stages take them as ports (§ 11, « Helper composition root »).

Session files follow the same path: `RecordingRepository.remove` deletes the session, then its files (`SessionFiles`, with paths from `DataDirectoryAudio`), and returns what it could not remove; `SessionLibrary.load` sweeps the files of sessions deleted earlier, in the background, once the library is ready, when the composition root asks it to (the installed app on its data folder, a synthetic check on its own folder).

### 15.3 Gaps between the documents and the code

| Documented intent | Current state | Target |
|---|---|---|
| Streaming ASR, per 5-minute chunk and per track (§ 4; [technical design](technical-design.md) § 5, `--follow`) | Capture writes 300 s CAF chunks, but transcription starts after the session stops, in one helper run on the whole session, queued by the `WorkCoordinator`. Nothing is transcribed during capture | Kept, not scheduled |
| Audio encrypted at rest, purged after 72 h (§§ 2, 9, 11) | No app-level encryption: exports declare `encryption: volume_only`. Audio is erased after a retention delay in days (30 by default, never possible), only while the app runs, and kept while a session has no transcript, is processed or has voices to name. Deleting a session deletes its audio and derived files, not manual exports, copies made by agents, backups or the freed pages of the SQLite file | Milestone 7 (§ 10), not scheduled |
| Actors for capture and store (§ 11) | In place: `CoreAudioCapture` is an actor on its own serial queue, `SessionStore` is an actor. The realtime callback stays outside, without allocation, disk write or blocking lock | None |
| « Normative » relational schema ([data model](data-model.md) § 2) | Bootstrap schema: one JSON payload per session (`ui_recordings`), its versions, `voice_people`, FTS5, integration settings, export outbox | Kept as the migration target; `RecordingRepository` isolates the choice |
| Multi-target package and ten protocols ([technical design](technical-design.md) §§ 2-3) | One `HWYDCore` target; the ports of § 11 cover part of those protocols under other names | Split deferred (§ 11) |
| `CaptureActor`, `PipelineActor`, `StoreActor`, JSONL progress, job leases, per-session locks ([technical design](technical-design.md) § 6) | `CoreAudioCapture` plays the capture actor. The `WorkCoordinator` serializes heavy work inside the app and runs voice print changes beside it; the helper keeps `pipeline.lock` as a second line of defense and `voiceprints.lock` around the prints. `PipelineRunner` polls the helper process every 200 ms; the transcription's step comes from `progress.json`, read at each turn, not from JSONL. No lease, no job resume | Kept as targets |
| Detection without a calendar and end of meeting (§ 6) | Start only: recording is proposed when an application holds the microphone (§ 11, « Conversation proposals »), with the calendar's meetings under way to choose from. The browser tab's URL is not read, so the application is named, not the meeting service. Applications can be ignored. During a capture, the end of the call is asked about once its application is quiet (§ 11, « End of a call ») | Tab URL not scheduled |
| A device change rebuilds the graph and records a gap ([technical design](technical-design.md) § 4) | In place for the microphone ([microphone switch](microphone-switch.md)): offers, user and forced switches rebuild the graph, the gap is left out of the timeline and a boundary is recorded. An output change rebuilds the tap without a boundary | Hardware spikes pending |
| No user pause in v1 ([technical design](technical-design.md) § 4) | Pause and resume exist; the audio timeline and the session clock skip the pause | Documented, no change |

### 15.4 Known gaps in the application layer

- `PipelineRunner` polls the helper process (§ 11, « Pipeline ports »).
- Transcription, summary and library notices are still worded in `AppModel` (§ 11, « User notices »).
- `SummarySettings.isDemo` is a flag set on a workspace switch, not a capability of the workspace (§ 11, « Composition root »).
- The heavy-work queue lives in memory: quitting drops waiting work (§ 11, « Heavy work »).
- The helper's subcommands are one `switch` in `main.swift`, unit-tested only through the stages; `DiarizationStage` writes the FluidAudio engine label, and echo cancellation has no port (§ 11, « Helper composition root »).
- The launch sweep takes `pipeline.lock` outside the `WorkCoordinator`. A helper job that starts during the sweep is refused by the helper's lock, as on 0.13.0; the sweep skips its run when a job already holds the lock.

## Trimming recorded audio

A trim materializes the retained timeline before playback, export and processing. Fully retained CAF files are reused. For each boundary inside a chunk, HWYD copies the retained PCM frames into a new CAF. The private undo row holds the originals until its deadline or session audio erasure. Working copies reject edits with offsets from a superseded timeline when they integrate a trim or restore. Untimed edits can still merge. Restoration reuses the original chunks. If the cut preceded transcription, restoration queues transcription for missing intervals and merges the resulting passages into the restored timeline.
