import CoreGraphics
import Foundation
import HWYDCore
import ImageIO
import Vision

/// Reads the text of a note image with the Vision framework: on this Mac, with the system's own
/// model, no permission and no network. Nothing of what it reads is logged.
struct VisionImageTextReader: ImageTextReader {
    /// Vision scales a large picture down before looking for text, so the small text of a big
    /// window is missed. Above this side, the image is also read in parts of about this size.
    static let partSide = 1600
    /// Tried first; the language of each text is detected.
    static let languages = [Locale.Language(identifier: "fr-FR"), Locale.Language(identifier: "en-US")]

    @concurrent func read(_ png: Data) async -> ImageTextOutcome {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return .failed }
        do {
            let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            var lines = try await Self.lines(in: whole, of: image)
            let parts = Self.parts(of: whole)
            if parts.count > 1 {
                var closer: [ImageTextLine] = []
                for part in parts { closer += try await Self.lines(in: part, of: image) }
                lines = ImageTextLine.completing(lines, with: closer)
            }
            return lines.isEmpty ? .noText : .text(lines.map(\.text).joined(separator: "\n"))
        } catch is CancellationError {
            return .unavailable
        } catch {
            return .failed
        }
    }

    /// Overlapping parts covering the image, so a line cut by one edge is whole or nearly so in the next part.
    private static func parts(of whole: CGRect) -> [CGRect] {
        let columns = Int((whole.width / CGFloat(partSide)).rounded(.up)), rows = Int((whole.height / CGFloat(partSide)).rounded(.up))
        let size = CGSize(width: whole.width / CGFloat(columns), height: whole.height / CGFloat(rows))
        return (0..<rows).flatMap { row in
            (0..<columns).map { column in
                CGRect(x: CGFloat(column) * size.width, y: CGFloat(row) * size.height, width: size.width, height: size.height)
                    .insetBy(dx: -80, dy: -40).intersection(whole).integral
            }
        }
    }

    /// The lines of one part of the image, placed in the whole image. Document reading keeps the
    /// rows of a table and the columns of a page together.
    private static func lines(in part: CGRect, of image: CGImage) async throws -> [ImageTextLine] {
        guard let crop = image.cropping(to: part) else { return [] }
        var request = RecognizeDocumentsRequest()
        request.barcodeDetectionOptions.enabled = false
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        request.textRecognitionOptions.recognitionLanguages = languages
        request.textRecognitionOptions.minimumTextHeightFraction = 0
        return try await request.perform(on: crop).flatMap { observation in
            observation.document.text.lines.map { line in
                let box = line.boundingRegion.boundingBox.cgRect
                return ImageTextLine(text: line.transcript, frame: CGRect(x: part.minX + box.minX * part.width, y: part.minY + (1 - box.maxY) * part.height,
                                                                          width: box.width * part.width, height: box.height * part.height))
            }
        }
    }
}
