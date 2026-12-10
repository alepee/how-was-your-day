# Distribution

HWYD follows the same distribution path as No Bleeding Eyes: a signed app in a DMG and ZIP on GitHub Releases, plus a versioned cask in `alepee/homebrew-tap`.

## Requirements

- Apple Silicon build host, Xcode 27 with Swift 6.4+ (required by the pinned dependencies).
- A persistent code signing certificate in the local keychain.
- GitHub CLI authentication with write access to `alepee/how-was-your-day` and `alepee/homebrew-tap`.
- A clean, committed working tree and release notes in English.

The signing private key stays on the maintainer's Mac. CI uses ad hoc signing for disposable artifacts only. No signing credentials or tap deploy keys are uploaded to GitHub by these scripts.

## Publish

Merge the `release: X.Y.Z` PR first (changelog section and `docs/releases/X.Y.Z.md`, see the [release template](development/release-template.md)), run the relevant tests, then on an up-to-date `main`:

```sh
make release VERSION=0.1.0
```

`make release` checks that `CHANGELOG.md` has a dated `## [0.1.0]` section and that `docs/releases/0.1.0.md` exists, then runs `scripts/publish-release.sh 0.1.0 docs/releases/0.1.0.md`.

The script builds in `build/release`, leaving the running development app untouched. It sets the bundle version, verifies the signature, creates a DMG with an Applications shortcut, a ZIP and `SHA256SUMS`, pushes a tag and publishes the release. Finally it updates only the HWYD cask through GitHub's Contents API, with a SHA check to avoid overwriting concurrent edits.

The Homebrew update verifies that the published DMG digest matches the local file. If the release succeeds but the tap update fails, retry only:

```sh
python3 scripts/update-homebrew.py 0.1.0 build/release/HowWasYourDay.dmg
```

Existing releases are never overwritten. If publishing fails after the tag was pushed, inspect GitHub before retrying; publish the existing tag and artifacts with `gh release create --verify-tag`, then update the tap. Do not force-move a published tag.

## Signing status

Releases up to 0.4.0 used a persistent self-signed certificate. From 0.5.0 to 0.10.0, releases were signed with an `Apple Development` identity and were not notarized. From 0.11.0, releases are signed with `Developer ID Application: Antoine Lépée (WBV98478T5)` and notarized.

`scripts/publish-release.sh` now requires a `Developer ID Application` identity and notarizes the release: the app and both helpers are signed with the hardened runtime and a secure timestamp, the app is submitted to the notary service and stapled, then the DMG is signed, notarized and stapled. `spctl` checks both before publishing. Publishing without notarization needs `HWYD_ALLOW_UNNOTARIZED=1` and a different `SIGN_IDENTITY`.

The first notarized release changes the app's signing team, so macOS asks once more for microphone, audio capture and keychain access. Apple Speech reserves language models per application identity: after this change, check in Settings > Audio et voix that the installed languages are still listed, and reinstall them if needed (the download is skipped when macOS already has the model).

The Claude Desktop extension (`Contents/Resources/hwyd.mcpb`, see [MCP](mcp.md)) is covered by the app's code signature but has no MCPB signature of its own: Claude Desktop currently reports every local extension as unsigned, so signing it would change nothing (see [MCP](mcp.md) § Claude Desktop extension).

With several valid Developer ID certificates (after a renewal), set `SIGN_IDENTITY` to the SHA-1 of the one to use; the script refuses an ambiguous name.

### One-time setup

1. Create a `Developer ID Application` certificate (Xcode > Settings > Accounts > Manage Certificates, or developer.apple.com). Only the Account Holder can create it.
2. Create an app-specific password at account.apple.com, then store the notary credentials in the keychain:

   ```sh
   xcrun notarytool store-credentials apple-notary --apple-id <apple-id> --team-id <team-id>
   ```

3. The profile is not specific to HWYD: other apps of the same team can notarize with it.
4. Check with `security find-identity -v -p codesigning` and `xcrun notarytool history --keychain-profile apple-notary`.

`SIGN_IDENTITY` and `NOTARY_PROFILE` override the defaults (`Developer ID Application`, `apple-notary`).

## In-app updates

The app embeds Sparkle (`Contents/Frameworks/Sparkle.framework`, without its XPC services: the app is not sandboxed). `scripts/build-app.sh` signs `Autoupdate`, `Updater.app` and the framework with the hardened runtime before the app.

`scripts/build-app.sh` writes `HWYDDisplayVersion` in `Info.plist`: the release version when `VERSION` is set, `<short commit>-dev` otherwise. The sidebar and Settings › General › Updates show it. `CFBundleShortVersionString` stays `x.y.z` for Sparkle.

Only builds made with `VERSION` (that is, releases) get `SUFeedURL` and `SUPublicEDKey`: development and CI builds never check for updates, so a local build is never replaced by the public release. `HWYD_UPDATE_FEED` and `HWYD_UPDATE_PUBLIC_KEY` point a build at another appcast and key for testing.

The feed is `https://github.com/alepee/how-was-your-day/releases/latest/download/appcast.xml`. `scripts/publish-release.sh` signs the notarized ZIP with Sparkle's `sign_update`, writes `appcast.xml` with `scripts/make-appcast.py` and uploads it with the other assets. The appcast has one item, the release itself. Its description embeds, as Markdown, the notes of this release and of every earlier one since 1.0.0 (read from `docs/releases/`), newest first. Each release sits under a `# vX.Y.Z: theme` heading taken from its notes, without badges, **Installation** or **Bug Reports**, and ends with a link to its GitHub release page. Since the URL follows the latest published release, publishing is the only step; a draft or a failed upload leaves installed copies on the previous release.

### Check schedule

Scheduled checks run every hour (`SUScheduledCheckInterval` = 3600 in `Resources/Info.plist`, Sparkle's minimum), and never during a capture or the processing of a recording. A check reads only the appcast (a few kilobytes through GitHub's download CDN, not the rate-limited API) and sends no system profile.

Fetching the appcast and showing the prompt are separate decisions. When the user closes the prompt, `AppUpdater` remembers that version and the time; scheduled checks keep reading the appcast but do not show that version again for 24 hours (`UpdateReminder.quietPeriod`). A newer release is shown at once. **Check for Updates…** always shows it. An update already installing in the background stays set to install on quit, as Sparkle decides. With automatic downloads on, scheduled checks are never held back: Sparkle downloads the update silently and installs it on quit, without a prompt.

### Updating across several releases

An installed copy that is several releases behind updates straight to the latest one: there is no intermediate step and no minimum version (`sparkle:minimumAutoupdateVersion` is not used). This has three consequences for every release:

- **Release notes.** The update prompt shows the notes of every release the user skipped. `AppUpdater` cuts the embedded history before the first level 1 heading at or below the installed version (`ReleaseNotesHistory`). `scripts/test-appcast.py` checks that every published note since 1.0.0 still produces a usable section, so CI runs it when `docs/releases/` changes. Copies up to 1.4.0 do not have this filter and show the whole history since 1.0.0, newest first, once, when they update to the first release that carries it. An action a user must take (an upgrade note) stays in the notes of the release that introduced it, so a user who skips that release still reads it.
- **Data migrations.** Any version since 1.0.0 must open the data of any earlier version. The SQLite store runs its named GRDB migrations (`SessionStore`, `ui_v001_…` onward) in order, each once, so a jump applies every missing step. A settings or keychain migration must, like `SummaryProviderMigration`, detect the old state from what is stored, never from the previously installed version, and be safe to run on data that never saw the intermediate releases. Never remove a migration while an older release can still update.
- **Session payloads.** A payload written by an older version lacks the fields added since. Every field added to `Recording` must decode when absent, as `endedAt` or `boundaries` do (see [data model](data-model.md)).

If the release succeeded without `appcast.xml`, regenerate it from the published ZIP and add it: `gh release upload v<version> build/release/appcast.xml`.

The cask declares `auto_updates true`, so `brew upgrade` leaves updates to the app.

### Update signing key

Updates are signed with an EdDSA key, distinct from the Developer ID certificate. It is created once:

```sh
swift package resolve
.build/artifacts/sparkle/Sparkle/bin/generate_keys      # stores the private key in the login keychain
.build/artifacts/sparkle/Sparkle/bin/generate_keys -p > Resources/SparklePublicKey.txt
```

Commit `Resources/SparklePublicKey.txt`. The private key stays in the maintainer's keychain; back it up with `generate_keys -x <file>` to a safe place. Losing it means installed copies can no longer be updated in-app: their users would have to reinstall manually. `publish-release.sh` refuses to publish when the keychain key does not match the committed public key.

### Test an update end to end

1. Build version N with a local feed: `VERSION=<N> HWYD_UPDATE_FEED=http://127.0.0.1:8000/appcast.xml HWYD_APP_OUTPUT=build/update-test/old.app scripts/build-app.sh release`.
2. Build N+1 the same way, ZIP it with `ditto -c -k --keepParent`, sign it with `sign_update`, and write the appcast with `scripts/make-appcast.py ... --url http://127.0.0.1:8000/<zip>`.
3. Serve the directory (`python3 -m http.server 8000 --bind 127.0.0.1`), launch N and choose "Rechercher les mises à jour…".

## CI and public files

GitHub Actions runs the Swift jobs on `xcode-27` (Apple Silicon) and the Python contract tests on Linux, each only when its files change (see [CONTRIBUTING.md](../CONTRIBUTING.md#pull-requests)). The `app` job publishes a short-lived CI ZIP. These artifacts are not user releases and must not be used to update the cask.

Build directories, audio, databases, signing keys and private calibration reports are ignored. The original architecture documents are retained in French. New public documentation and release notes are written in English; app localization is unchanged.
