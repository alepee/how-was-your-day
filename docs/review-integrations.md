# Review des intégrations

Version de travail du 25 octobre 2026. Trois premières tranches fonctionnelles. Le document d’architecture cible n’est pas modifié.

## Signature

Le build utilise par défaut une identité `Apple Development` (équipe personnelle Apple ID, Team ID `WBV98478T5`). Les releases jusqu’à 0.4.0 étaient signées avec le certificat auto-signé `No Bleeding Eyes Code Signing`, empreinte SHA-1 : `E9EA65E6060488008B4345D4EA527BAA7F88771F`.

Les identifiants sont fixes : `dev.lepee.hwyd`, `dev.lepee.hwyd.pipeline`, `dev.lepee.hwyd.mcp`. Deux exécutables différents signés avec ce certificat ont la même designated requirement. La vérification stricte passe. Aucun réglage de confiance système n’a été modifié. La continuité TCC reste à confirmer sur les prochains rebuilds. Le passage initial depuis ad hoc peut demander une nouvelle autorisation. Ce n’est pas une signature de distribution Developer ID.

## Parcours à essayer

| Chantier | Parcours | Résultat |
|---|---|---|
| Synthèse | Réglages → Synthèse locale. Activer, saisir endpoint `/v1` et identifiant exact du modèle. Ouvrir une session → Synthèse → Générer | Brouillon, modèle et version du prompt. Une correction pendant le calcul invalide le résultat |
| Voix | Session → bouton de la tuile → « Nommer » (le chevron propose « Nommer sans retenir sa voix ») | Empreinte 256 dimensions dans le trousseau, canal déduit de la piste. Minimum 20 secondes. Aucun vecteur en SQLite ou dans les exports. La reconnaissance est relancée sur la session |
| Reconnaissance | Automatique après la transcription | Propositions à confirmer. Aucun renommage confirmé automatiquement |
| Retrait | Réglages → Audio et voix → personne → Retirer (par session), Effacer l’empreinte, Effacer et opposer, Lever l’exclusion | Retrait de l’apport d’une session, effacement sans opposition, ou suppression de toutes les empreintes avec blocage des nouveaux enrôlements du même nom jusqu’à levée. Les noms historiques restent dans les transcripts |
| Exports | Réglages → Agents et exports → Choisir le dossier de publication | Les révisions en attente sont publiées. Les sauvegardes suivantes republient automatiquement |
| Export ponctuel | Bouton Exporter d’une session | Copie indépendante dans le dossier choisi |
| MCP | Configurer le client ci-dessous | L’app peut être fermée. Lecture directe du store |

Une correction de nom seule ne crée aucune empreinte. Une case de consentement enregistrée dans SQLite ne suffit pas à prouver que l’extraction a réussi. Le message de succès confirme la création dans le trousseau.

## Configuration MCP

```json
{
  "mcpServers": {
    "hwyd": {
      "command": "/Applications/How Was Your Day.app/Contents/Helpers/hwyd-mcp"
    }
  }
}
```

`--store /chemin/absolu` permet un store distinct. Le serveur n’initialise ni ne migre les données. Lancer d’abord l’app après mise à jour.

The server only reads: agents retrieve the context of past sessions, they never change a session, a note or a voice name. `--allow-write` and `--read-only` no longer exist and are refused at launch.

Outils : `list_recordings`, `get_recording`, `search`, `get_participants`. Les schémas livrés sont dans `Sources/HWYDMCP/tools.json`. Aucun enrôlement biométrique via MCP.

Les ressources suivent `hwyd://recording/<UUID>/transcript.md`, `summary.md` et `notes.md`. Taille maximale 1 Mio. Au-delà, utiliser `get_recording` paginé. Les curseurs sont authentifiés, expirent après 15 minutes et deviennent invalides si les données changent. Ils ne survivent pas au redémarrage du serveur.

## Implémentation et limites

| Élément | État de cette tranche |
|---|---|
| LLM | Endpoint de boucle locale uniquement. Redirections refusées. Sortie JSON et références validées. Pas de backend MLX embarqué ou distant |
| Résumé long | Fenêtres de 12 000 caractères. Résultats concaténés, sans consolidation supplémentaire. Pas de responsable déduit. Dates conservées seulement si explicites dans les segments cités |
| Validation sémantique | Les références existent, mais cela ne prouve pas la fidélité de chaque affirmation. Aucun benchmark qualitatif déclaré réussi |
| Embedding | FluidAudio 0.17.7, traitement des passages sélectionnés concaténés, une seule voix exigée dans le résultat. Jusqu’à 60 secondes par extraction |
| Identité | Seuil expérimental 0,75, marge 0,10, moyenne des trois meilleurs exemplaires, affectation hongroise avec abstention (une personne au plus par voix et par session). Même canal en priorité ; l’autre canal seulement si la personne n’y a aucun exemplaire, avec un seuil de 0,85. Pas encore de bonus calendrier |
| Exemplaires | Maximum 20 par personne et canal (micro, visio), avec leur session d’origine. Élimination de l’exemplaire le plus redondant. Ce n’est pas encore un k-médoïdes complet |
| Inconnus persistants | Non implémentés. Les voix non enrôlées restent locales à la session |
| Opposition | Efface les vecteurs et bloque les correspondances. Ne supprime pas les noms, textes ou fichiers audio historiques |
| Store | Migrations `ui_v002_people` à `ui_v006_note_image_text`. FTS5, séquence et outbox ; `ui_v004_read_only_mcp` retire les reçus d’écriture MCP. Les tables `ui_*` ne sont pas encore le schéma normalisé cible |
| Concurrence | Révision attendue contrôlée en transaction. L’app recharge les changements externes quand elle est inactive et sans édition locale. Un conflit conserve les éditions locales et affiche une erreur, sans fusion automatique |
| Exports | Générations immuables et hashes. `index.jsonl` remplacé atomiquement en conservant l’ordre logique append-only. Fin de ligne incomplète réparée. Fichiers plats modifiés extérieurement préservés en `.conflict-*` |
| Suppression | Tombstone dans le dossier de publication configuré, retrait des générations et fichiers plats. Copies ponctuelles externes non suivies. L’historique du journal conserve les anciennes métadonnées |
| Audio | Pas de purge automatique. `retention_hours` et `expires_at` restent null dans l’export |
| Provenance | Synthèse complète. Provenance ASR/diarizer exportée à compléter. Aucun chemin de fichier audio privé exporté |
| MCP | Stdio seulement, lectures chargées en mémoire. `current_revision` reste null dans les erreurs et les reçus d’export sont conservativement `pending` |

### Recording consent in ACP summaries

The restricted summary handoff runs as `hwyd_summary` alongside any configured read-only `hwyd` server. It accepts optional transcript references for a spoken recording agreement. HWYD verifies that the agreement covers the voices heard before the opening exchange ends, before showing the consent stamp; who speaks afterwards is left to the agent, whose prompt asks it to look for objections and later participants. The stamp replays the original excerpt locally. The summary agent receives transcript text, and the references stay in the local session payload.

## Vérifications reproductibles

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Packages/HWYDCore
"build/How Was Your Day.app/Contents/MacOS/HWYD" --ui-test build/review-ui-test-new
python3 scripts/test-mcp.py "build/How Was Your Day.app/Contents/Helpers/hwyd-mcp" build/review-ui-test-new
"build/How Was Your Day.app/Contents/MacOS/HWYD" --snapshot build/review-screenshots-new
codesign --verify --deep --strict "build/How Was Your Day.app"
```

Les tests UI, HTTP et MCP utilisent uniquement des données fictives. Le test HTTP simule un modèle compatible JSON Schema. Aucun consentement de personne réelle n’est supposé. La qualité intersessions et le comportement TCC après migration nécessitent encore une validation réelle.

Résultats du banc du 25 octobre : tests Core sans échec, tests UI et mixage hors ligne sans échec, échange MCP stdio réel réussi, provider HTTP exercé contre un serveur synthétique. Une voix Qwen synthétique de 35 secondes a également traversé l’extraction FluidAudio, avec un seul cluster et un vecteur valide de 256 dimensions. Le mode `probe-voice` n’écrit aucune empreinte dans le trousseau. Cela ne mesure pas la précision d’identification réelle.

## Reviewing a proposed trim

The summary agent can return meeting bounds by passage reference. The user can preview, adjust or dismiss the suggestion. Only a confirmed trim changes the stored session and the data available to other integrations.
