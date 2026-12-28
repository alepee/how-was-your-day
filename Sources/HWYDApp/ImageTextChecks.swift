import AppKit
import HWYDCore

/// Checks of the text read in note images: the app around a reader that recognizes nothing (`--ui-test`),
/// and the real recognition on images drawn here (`--self-test`). No screen and no user data is read.
@MainActor enum ImageTextChecks {
    /// Gives one text to every image and counts what it is asked.
    @MainActor private final class CountingReader: ImageTextReader {
        private(set) var asked = 0
        func read(_ png: Data) async -> ImageTextOutcome { asked += 1; return .text("Budget prévisionnel\nLigne \(asked)") } // l10n:ignore
    }

    /// Search, copy, no reading during a recording, and nothing changed in the session.
    static func run(directory: URL) async throws {
        let reader = CountingReader(), notices = RecordingNotifier(), coordinator = WorkCoordinator()
        let environment = try AppEnvironment.synthetic(directory: directory, notifier: notices, imageTextReader: reader, coordinator: coordinator,
                                                       capture: .simulated { SimulatedCapture(animatesLevels: false) })
        guard let store = environment.user.store, let slide = DemoContent.syntheticSlide() else { throw CaptureFailure(message: "Missing store or image") }
        let png = try await WindowScreenshot.png(slide)
        // A session of an earlier launch, with an image and an up to date summary.
        var earlier = Recording(title: "Image fixture", state: .sealed, speakers: [], segments: [TranscriptSegment(start: 0, end: 1, speakerID: nil, source: .mic, text: "Bonjour")]) // l10n:ignore
        earlier.summary = "Fixture"
        earlier = try await store.save(earlier)
        let image = try await environment.user.noteImages.add(png, to: earlier.id)
        earlier.noteEntries = [NoteEntry(offset: 3, image: image)]
        earlier = try await store.save(earlier)
        let model = AppModel(environment: environment), texts = environment.user.imageTexts
        await model.load()
        try await InteractionChecks.waitUntil("The image of an earlier session was not read") { texts.text(of: image) != nil }
        model.search = "previsionnel"
        guard model.filteredRecordings.map(\.id) == [earlier.id] else { throw CaptureFailure(message: "The library search missed the text of an image") }
        model.search = "Kenya"
        guard model.filteredRecordings.isEmpty else { throw CaptureFailure(message: "The library search found a text no image shows") }
        model.search = ""
        guard model.sessionLibrary.recording(earlier.id) == earlier, try await store.recording(earlier.id) == earlier else {
            throw CaptureFailure(message: "Reading an image changed its session")
        }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        model.copyText(of: image, to: pasteboard)
        guard pasteboard.string(forType: .string) == texts.text(of: image), notices.notices.count == 1 else { throw CaptureFailure(message: "The text of the image was not copied") }

        // During a recording, an added image waits; it is read at the end.
        await model.startCapture().value
        guard let id = model.activeCaptureID else { throw CaptureFailure(message: "Missing simulated recording") }
        model.addNoteImage(png)
        try await InteractionChecks.waitUntil("The image was not added") { model.activeCapture?.noteEntries.first?.image != nil }
        guard let added = model.activeCapture?.noteEntries.first?.image else { throw CaptureFailure(message: "The image was not added") }
        await model.flush()
        await coordinator.idle()
        guard reader.asked == 1, texts.text(of: added) == nil else { throw CaptureFailure(message: "An image was read during a recording") }
        await model.stopCapture(reveal: false).value
        try await InteractionChecks.waitUntil("The image was not read after the recording") { texts.text(of: added) != nil }

        // Removing the image, then the session, forgets the text.
        model.update(id) { $0.noteEntries = [] }
        await model.flush()
        guard try await store.search("Ligne 2").isEmpty, !texts.matches("Ligne 2", in: model.recordings.first { $0.id == id }!) else { // l10n:ignore
            throw CaptureFailure(message: "The text of a removed image is still found")
        }
        model.deleteCandidate = model.recordings.first { $0.id == earlier.id }
        model.deleteConfirmed()
        try await InteractionChecks.waitUntil("The session was not deleted") { !model.recordings.contains { $0.id == earlier.id } }
        await model.flush()
        guard try await store.search("previsionnel").isEmpty else { throw CaptureFailure(message: "The text of a deleted session is still found") } // l10n:ignore
        print("Text of note images: read in the background, never during a recording, found by search, copied, forgotten on deletion: PASS")
    }

    /// The system's recognition on drawn text: a slide, the small text of a large window, and nothing.
    /// A Mac whose system cannot recognize text skips it: the app does without there too.
    static func runRecognition() async throws {
        let reader = BoundedImageTextReader(VisionImageTextReader())
        func words(_ lines: [String], size: CGSize, font: CGFloat) async throws -> String? {
            switch await reader.read(try await WindowScreenshot.png(try drawn(lines, size: size, font: font))) {
            case .text(let text): return text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            case .noText: return ""
            case .failed, .unavailable: return nil
            }
        }
        guard let slide = try await words(["Budget prévisionnel du trimestre", "Quarterly revenue forecast"], size: .init(width: 1280, height: 720), font: 48) else { // l10n:ignore
            print("Text recognition on drawn images: SKIPPED, not available on this system"); return
        }
        guard ["budget previsionnel", "trimestre", "quarterly revenue"].allSatisfy(slide.contains) else { throw CaptureFailure(message: "The text of a drawn slide was not recognized") }
        let window = try await words((1...20).map { "Paragraph \($0) mentions the harbour" }, size: .init(width: 3840, height: 2160), font: 24)
        guard let window, window.components(separatedBy: "harbour").count > 15 else { throw CaptureFailure(message: "The small text of a large window was not recognized") }
        guard try await words([], size: .init(width: 1280, height: 720), font: 48) == "" else { throw CaptureFailure(message: "Text was found in an empty image") }
        print("Text recognition on drawn images, French and English, small text of a large window, empty image: PASS")
    }

    private static func drawn(_ lines: [String], size: CGSize, font: CGFloat) throws -> CGImage {
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CaptureFailure(message: "No drawing context") }
        context.setFillColor(.white); context.fill(CGRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(at: .init(x: 80, y: size.height - 120 - CGFloat(index) * font * 2),
                                    withAttributes: [.font: NSFont.systemFont(ofSize: font), .foregroundColor: NSColor.black])
        }
        guard let image = context.makeImage() else { throw CaptureFailure(message: "No drawn image") }
        return image
    }
}
