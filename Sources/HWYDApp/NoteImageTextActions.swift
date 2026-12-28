import AppKit
import HWYDCore

/// The text displayed in the note images: when it is read, and copying it.
extension AppModel {
    /// Asks for the reading of the images not read yet. It waits behind every other job, never runs during a
    /// recording, and shows nowhere as work in progress. Called at launch, after a save and at the end of a
    /// recording, so what an interruption left is taken up again.
    func requestImageReading() {
        guard activeCaptureID == nil, workspace.imageTexts.hasUnread(in: recordings) else { return }
        enqueue { [weak self, coordinator] in
            await coordinator.request(.imageReading) { [weak self] in await self?.readNoteImages() }
        }
    }

    /// The `.imageReading` job: one image at a time, until none is left, a recording starts (`isPaused`), other
    /// work is asked or another set of sessions shows, which both cancel it.
    private func readNoteImages() async {
        let texts = workspace.imageTexts, library = sessionLibrary
        await texts.readUnread(in: { library.recordings })
    }

    func copyText(of image: NoteImage, to pasteboard: NSPasteboard = .general) {
        guard let text = workspace.imageTexts.text(of: image) else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        notifier.notify(.info(String(localized: "Texte de l’image copié.")))
    }
}
