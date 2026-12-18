# Direction visuelle : Studio

Statut : retenue par Antoine le 23 octobre 2026.

Référence interactive : [maquettes](visual-directions.html), ouvertes sur Studio par défaut. Clair et Carnet restent consultables comme alternatives explorées.

| Élément | Direction retenue |
|---|---|
| Surfaces | Graphite, fond principal `#1b2025`, surfaces secondaires `#232a30` |
| Texte | Principal `#e7ecee`, secondaire `#9aa8af` |
| Accent | Menthe `#a5dcc8`, sélection et lecture |
| Capture / arrêt | Cuivre `#e9a48c`, toujours accompagné d’un libellé |
| Typographie | Système macOS ; chiffres monospaces pour les durées |
| Composition | Contrôles compacts, audio visible, transcript prioritaire en relecture |
| Parcours | Bibliothèque, capture avec notepad, relecture, barre de menus |
| Identité | Correction de voix accessible depuis le transcript, distincte de l’enrôlement |

La maquette est une référence visuelle, pas une implémentation SwiftUI. Ses données, la capture et la lecture sont simulées. Le choix de Studio ne modifie pas les contrats techniques ni les règles de consentement. Les deux apparences conservent la même composition Studio. Le thème clair utilise des surfaces blanches et gris sauge, une menthe profonde `#256951` et un cuivre `#99492f` pour garder les textes et contrôles lisibles.

## Première implémentation native

L’interface Studio est implémentée dans `Sources/HWYDApp` avec SwiftUI. Le projet se construit avec SwiftPM et `scripts/build-app.sh`, sans `.xcodeproj`, comme No Bleeding Eyes. Voir le [README](../../README.md) pour les parcours disponibles, les vérifications et les limites actuelles.

## Apparence de l’application

Réglages propose **Système** (défaut), **Clair** et **Sombre**. Système suit les changements de macOS sans relancer l’application. Le choix s’applique à la fenêtre principale, au menu, au notepad et aux fenêtres de dialogue. Les modes découverte, snapshots et tests ne modifient pas la préférence enregistrée.

`--snapshot` génère les mêmes parcours dans les sous-dossiers `light/` et `dark/`, sans changer l’apparence globale de macOS.

## Relecture multipiste

Le lecteur présente deux lignes alignées sur la même durée : Micro et Système. Les formes d’onde proviennent des échantillons audio, avec un curseur commun. Un clic ou glissement sur une piste déplace les deux. Le lecteur tient sur deux lignes fines, sans titre ni slider : quand il a le focus, les flèches gauche et droite déplacent la lecture de 5 s, et la position affichée est ajustable par les technologies d’assistance. La lecture enchaîne les tranches CAF et respecte les silences entre fichiers.

Les deux pistes sont audibles par défaut. Un clic sur l’icône micro ou haut-parleur rend la piste muette (icône barrée, forme d’onde atténuée) sans déplacer le curseur ; un second clic la rétablit. L’état muet est remis à zéro à l’ouverture d’une autre session. Aucune forme d’onde fictive n’est affichée quand l’audio est absent.

## Réglages intégrés

Les réglages occupent le panneau principal de la fenêtre. La barre latérale présente six catégories : Général, Réunions, Audio et voix, Synthèse, Accès des agents, Données. Chaque catégorie possède son en-tête et des cartes dans une zone défilante, avec un réglage par ligne : libellé à gauche, contrôle à droite. Les réglages s’appliquent au changement, sans bouton d’enregistrement. Les explications longues s’ouvrent depuis un bouton d’aide `(?)`. Les modèles affichent leur état (installé ou à installer). Les personnes mémorisées se gèrent dans Audio et voix. Données porte en tête la carte Audio : le délai d’effacement de l’audio et la place qu’il occupe, en barre par ancienneté. Quand des sessions dépassent ce délai tout en gardant leur audio (voix à nommer, absence de transcript ou traitement en cours), une ligne dépliable sous la barre les liste avec leur poids, la raison (« Effacé dans l’heure » quand plus rien ne la retient, le passage de rétention tournant toutes les heures) et des actions directes pour les ouvrir ou effacer leur audio. Une session dont l’audio est effacé garde sa forme d’onde, atténuée en gris, avec au centre « Audio effacé le … » ; le bouton de lecture devient le symbole `waveform.slash`, sans fond menthe, et les icônes de piste ne sont plus interactives. « Effacer l’audio… » est une action secondaire, dans le menu contextuel de la session. La largeur du contenu est bornée pour garder une lecture confortable sur grand écran.

La catégorie Réunions rassemble tout ce qui entoure une réunion, dans cet ordre : calendriers suivis, rappels de réunion, détection des appels (avec les apps ignorées), affichage des alertes (notifications macOS ou alerte flottante, la durée sans réponse n’apparaissant que pour l’alerte flottante), arrêt automatique (fin d’appel et silence, deux interrupteurs). Un réglage qui dépend d’un autre reste visible mais grisé tant que l’autre est coupé.

Retour retrouve la session ou la bibliothèque précédente. La capture reste accessible. Le raccourci ⌘, ouvre ce même espace. Les liens depuis la synthèse sélectionnent directement la catégorie Synthèse. Aucun panneau modal supplémentaire.

## Compte rendu de session

Toutes les sessions utilisent une structure commune inspirée des notes Google Meet : Résumé et points clés, Décisions, Étapes suivantes, Détails par thème, puis Contexte quand un agent en apporte. Les sections sans contenu sont masquées. Les anciennes synthèses restent affichées jusqu'à leur régénération.

Above the summary, informational lines in copper, without a call to action, say what the reader should know: some kept voices are not identified yet (the voice tiles just above are where to name them), shown under the Generate button before a first summary; and the transcript changed since the summary (the Generate button, then named « Régénérer », is the way to refresh it). No status message waits for voices.

The summary reads as a document, not a block of text:

- The reading column is limited to 640 pt. When the pane is wide enough, an outline sits beside it, lists sections and topics, highlights the one on screen and jumps to any entry.
- The overview opens in 15 pt, followed by counters (decisions, actions, topics, context notes) that scroll to their section, and key points as cards in two columns.
- Decisions are callouts with a mint edge. Actions are rows: the assignee's initials when the summary names one, the action, its due date in copper, its source.
- Each item carries one source reference: the first passage's time and how many other distinct passages back it. Hover lists the passages and previews their bands in mint on both waveforms; a click starts playing those passages back to back across both tracks (merging passages within 1 s, with a short breathing margin and a brief silence between distant passages) and stops at the end of the last one. While playing, the active button fills in mint, shows a stop glyph and the current passage's time and step, and clicking it again stops playback. On the waveforms, the highlighted bands keep a minimum visual width and expanded clickable hit targets (partitioned at midpoints between adjacent bands) so clicking a band jumps directly to that passage, while clicking elsewhere or dragging scrubs back into normal playback.
- Topics and context notes fold. Folded, they show their title, first sentence and the time span of their passages, and hovering a topic header previews its passages on both waveforms; open, they show the full text and one reference per passage. Summaries with more than three topics start folded; « Tout déplier » opens them all.

## Voice review

A session has three tabs, in this order: Synthèse, Transcript, Notes. Opening a session shows the summary when one exists, the transcript otherwise. A link that names a tab opens that tab, and stopping a capture opens the notes.

Every tab of a session shows one tile per detected voice under the player. A tile states the voice, its track and its speech time, plus its state: unidentified (dashed copper border), proposed (copper) or confirmed (mint). Clicking the tile plays only that voice's passages on its own track, back to back with a short silence. Dropping a tile onto another regroups them. On the same track, the passages move to the target voice; across tracks, both clusters keep their own audio and share the name.

The tile's action button opens the « Qui parle ici ? » sheet, the single place to name a voice. Its header plays the voice and states its speech time; it never mentions the track. The search field is focused and filters as you type, ignoring case, accents and word order. The list shows the session's other voices that can be regrouped (« Dans cette session ») above known people in alphabetical order (« Personnes connues »); section titles appear only when both are present. A person's status shows at the end of their row: « reconnue » (mint), « proposée » or « exclue de la reconnaissance » (copper). A name that matches nobody is offered as « Nouvelle personne « … » ». The arrow keys move through the list and Return runs the main button. The main button is « Nommer », which also memorizes the voice; its chevron offers « Nommer sans retenir sa voix ». When nothing would be memorized, it is a plain « Nommer », with a muted line saying why for an opposed person or a voice too short. Choosing a session voice turns it into « Regrouper avec … ». A voice that already holds others shows « Regroupe aussi … » with « Séparer » at the top. « Ignorer cette voix » sits bottom left, in copper: the tile turns grey, moves last and offers "Rétablir"; its passages leave the transcript, the export, search and summaries, but stay stored.

During playback the transcript highlights the passages being heard and keeps them in view. A manual scroll pauses the follow; a « Suivre la lecture » button resumes it, and any new playback resumes it too.

## Welcome tour

On the first launch, with an empty library, a card opens over the dimmed app. Its top stays at the same place on every step: a step that needs more room (many agents or calendars) makes it grow downward. Seven steps, one feature each: a banner drawn and animated in code, a misty mint waveform that keeps flowing from one step to the next and fades into the card on both sides, with one motif per feature over it (ripples spreading under a copper dot, copper travelling along the arc of a day, waves settling into lines of text, a mint and a copper voice that cross and part, a spark rising from the ribbons, notes orbiting a star, copper rising from the waveform to three agents) and copper as the single accent; with Reduce Motion on, the banner stands still. Then a title, one sentence, and the control that turns the feature on. The footer offers « Passer », a back arrow, page dots that stay centered whatever the buttons, and « Continuer » (« Terminer » on the last step).

1. Record any meeting: the global shortcut is named, nothing to set up.
2. Calendar: allows the calendars, picks the ones to follow and turns meeting reminders on.
3. Transcription: installs the model of the Mac's first language Apple Speech offers, or another one.
4. Voices: installs the voice separation model, which turns separation on.
5. Summary: lists the agents found on this Mac, with a separate row for each of Claude Code and Claude Desktop when detected; « Connecter » chooses that agent for summaries and turns them on. An agent whose ACP adapter is missing offers « Installer et connecter », which installs it first. The words used are the user's (agent, summary), not the protocols.
6. Context: picks the folder the agent starts in, where it keeps its notes or memory. Available once an agent is connected.
7. Agents: lists the agents HWYD can give read access to its sessions (Claude Desktop, Claude Code, Codex, Gemini CLI, when installed); « Donner accès » gives it, or opens HWYD's extension in Claude Desktop, which asks to confirm. Other agents are in Réglages › Accès des agents.

## Agent access

Two relationships with agents are kept apart, in words and in place. The summary writer is one agent, chosen in Réglages › Synthèse. Agent access is several agents reading the user's sessions from their own conversations, in Réglages › Accès des agents. Access is read-only, so there is no permission level to choose: one action, « Donner accès ». Each agent shows one line on where the access applies or what to do, and its state: « Donner accès », « Rouvrir » while Claude Desktop waits for its confirmation, a small spinner while an agent's tool runs, « Accès donné », « Désactivé » (copper) when turned off in the agent, « Réparer » (copper line) when an earlier version configured it differently, or « Indisponible » (copper line) when HWYD is not in the Applications folder. How an agent gets access differs (an extension file for Claude Desktop, the agent's own command for the others); the screen does not show it. A command line agent confirms with a toast that asks to open a new session. Agents not on the Mac are not listed. « Autre agent » copies the MCP configuration for the others. Removing access happens in the agent, which the line says once access is given.

Skipping, finishing, or going elsewhere from a menu records the tour as seen. Someone who already has sessions is never interrupted. It opens again from Réglages › Général › Découvrir HWYD and from the Help menu, never over a running capture or the examples. An animation of a recording session is planned to follow the last step; it does not exist yet.

## Recording pill

An optional floating pill (Réglages › Général › Pastille d’enregistrement) repeats the capture status above every app during a session. It is a witness first, controls second, and never an alert: no red, no blinking, copper stays the only state color.

- **Horizontal**: one 32 pt capsule, about 300 pt wide. A 7 pt copper dot and the duration (13 pt monospaced, medium, `mm:ss` then `h:mm:ss`), a separator, two level meters (a muted `mic` or `speaker.wave.2` glyph and four 2 pt mint bars, 14 pt high at most: they say that sound arrives, not how loud), a separator, then Pause, Notes and a window inside a viewfinder. A final separator sets End apart, copper with no fill.
- **Vertical**: the same elements stacked in a 52 pt column, the duration at 11 pt.
- Buttons are 24 × 24 with a 7 pt radius, like `StudioButtonStyle`; hover fills them with `inset` (copper at 14 % for End). Surface, 1 pt `line` border, a soft shadow and a 0.5 pt hairline. Only Studio tokens and `Studio.Size` values.
- Idle at 82 % opacity, fully opaque under the pointer and while choosing or adding a window or showing the result.
- **Pause**: the copper dot becomes two grey bars, the duration drops to 45 % as in the capture view, the meters lie flat, and « Reprendre » becomes the only filled mint control.
- **Window screenshot** opens the macOS picker. In the horizontal pill, the middle section becomes « Quelle fenêtre ? » with « Annuler ». The duration and End stay in place. A mint checkmark and « Ajoutée aux notes » confirm success for two seconds. An error stays until the user retries or closes it. The vertical pill keeps its controls and meters visible. Only the screenshot button changes, showing a cross to cancel, a checkmark on success or a copper retry arrow on failure.
- **End in two steps**, like the consent button: the first click turns End into « Terminer » on filled copper for 4 s (the vertical pill keeps the icon only); a second click within that window ends the session without bringing the app forward; otherwise it reverts. VoiceOver hears « Terminer ? » and activates « Confirmer la fin de la session ».
- The whole pill moves except its buttons, across screens, and always stays fully within the visible frame of its screen. It follows the app’s appearance setting, not what lies behind it.
- Hiding HWYD (Cmd-H) leaves the pill in place: the recording goes on, so does its witness.

## Règles de sobriété (0.6.0)

- Une action, un nom : démarrer s’appelle « Nouvelle session » partout, avec `record.circle`. Un SF Symbol ne porte qu’un sens : `waveform` reste le logo, `waveform.circle` le mémo, `bubble.left.and.bubble.right` l’échange, `person.2.wave.2` la réunion.
- Quatre tailles de texte (`Studio.Size`) : 11, 13, 15 et 28 pt. Le chronomètre de capture et le logotype sont les seules exceptions.
- L’interface ne s’explique pas en phrases : pas de slogan, pas de note de bas de page. Une explication utile passe par une infobulle ou un bouton d’aide `(?)`.
- Dans la fenêtre principale, le mode découverte est annoncé par le bandeau ; la ligne d’état de la capture dit « Simulation » parce que le carnet détaché n’a pas de bandeau.
- Les actions d’un passage du transcript tiennent dans un bouton `ellipsis.circle` en bout de ligne.
- « Nouvelle session » n’enregistre jamais directement : elle ouvre une fiche de préparation centrée (nom, type, micro, langue) qui porte ses propres actions en pied, et seul « Démarrer l’enregistrement », en cuivre, lance la capture. Le dernier type choisi est retenu. La barre de menus propose les mêmes champs en version compacte. Les rappels de réunion et le raccourci global démarrent directement, sans cette fiche.
- Recording consent: meetings and exchanges show a reminder during capture. In review, the copper « Consentement recueilli » stamp straddles the right edge of the player when the summary agent cites an opening exchange covering every detected voice. It lands once on first view, with a fade when Reduce Motion is on. Hovering marks the excerpt on the two waveforms. The stamp plays that excerpt, shows progress around its outer ring, and shows its end time in the player. The library and recent sessions show a miniature double-ring seal on the same recordings.
- Après un enregistrement, ce que fait le Mac se lit dans la page de la session, pas dans une notification : une bande sous le lecteur, visible sur tous les onglets, donne l’étape en cours, les étapes à venir (le transcript, l’étape longue, est trois fois plus large) et une seule action. Une étape sans pourcentage (la synthèse) montre un trait menthe qui balaie sa barre de gauche à droite, immobile au centre avec Réduire les animations. La mémorisation ou la reconnaissance des voix rouvre l’étape Voix et donne son titre à la bande (« Mémorisation de la voix de Romain »). La bande s’efface dès qu’il n’y a plus rien à suivre ; un échec reste, bordé de cuivre, avec « Réessayer ». La barre latérale porte une marque discrète par session, dans un emplacement fixe de 14 pt : anneau menthe qui se remplit, cercle pointillé (en attente), point cuivre (voix à nommer), cercle cuivre (échec).
- Les messages de l’application sont des toasts empilés en bas à droite de la fenêtre. Une information disparaît après 5 s, une erreur après 8 s ; le survol suspend la disparition. Un toast qui demande une décision porte ses boutons, reste affiché jusqu’à la réponse, et un clic sur le toast déclenche son action principale. Une offre facultative comme « Annuler » après une correction de voix disparaît seule après 8 s. Le bandeau reste réservé au mode découverte.
- L’identité des voix se gère depuis les tuiles de la session : nommer, regrouper, séparer, ignorer. Le canal (micro ou visio) n’est jamais demandé, il découle de la piste. Nommer une voix la mémorise ; « Nommer sans retenir sa voix » reste accessible par le chevron du bouton. Les personnes mémorisées et ce que chaque session a apporté à leur empreinte se gèrent dans Réglages › Audio et voix.

## Trim mode

The header places an icon-only scissors button between Resume and Export. The waveform shows copper boundary markers and hatching over removed audio. The transcript dims passages outside the selected interval. The confirmation quotes heard passages in chronological order and warns when the cut removes recorded consent or restoration would need to transcribe missing audio. Both markers support VoiceOver adjustment. Arrow keys move one boundary, Shift with an arrow moves five. Without passages the steps are one and ten seconds. Escape leaves trim mode.
