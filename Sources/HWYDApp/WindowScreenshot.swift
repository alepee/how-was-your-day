import AppKit
import HWYDCore
@preconcurrency import ScreenCaptureKit
import VideoToolbox

/// A fresh observer per request. The system picker grants access to the chosen window
/// for an SCStream. Stop at its first usable frame, without requesting access to the desktop.
@MainActor final class WindowScreenshot: NSObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    private var result: CheckedContinuation<CGImage?, Error>?
    private var stream: SCStream?
    private var timeout: Task<Void, Never>?

    func take() async throws -> CGImage? {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                result = continuation
                let picker = SCContentSharingPicker.shared
                var configuration = SCContentSharingPickerConfiguration()
                configuration.allowedPickerModes = .singleWindow
                configuration.allowsChangingSelectedContent = false
                if let bundle = Bundle.main.bundleIdentifier { configuration.excludedBundleIDs = [bundle] }
                picker.defaultConfiguration = configuration
                picker.add(self)
                picker.isActive = true
                picker.present(using: .window)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.success(nil)) }
        }
    }

    private func finish(_ outcome: Result<CGImage?, Error>) {
        guard let result else { return }
        self.result = nil
        timeout?.cancel()
        stream?.stopCapture(completionHandler: nil)
        stream = nil
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        result.resume(with: outcome)
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in finish(.success(nil)) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in finish(.failure(error)) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in start(filter) }
    }

    private func start(_ filter: SCContentFilter) {
        guard result != nil, stream == nil else { return }
        let size = filter.contentRect.size
        guard filter.style == .window, size.width > 0, size.height > 0 else { finish(.failure(NoteImageError.notAnImage)); return }
        let scale = min(CGFloat(filter.pointPixelScale), CGFloat(NoteImageFiles.maxPixelSize) / max(size.width, size.height))
        let config = SCStreamConfiguration()
        config.width = max(1, Int((size.width * scale).rounded()))
        config.height = max(1, Int((size.height * scale).rounded()))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.includeChildWindows = false
        config.capturesAudio = false
        config.captureMicrophone = false
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        self.stream = stream
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "HWYD.windowScreenshot"))
        } catch { finish(.failure(error)); return }
        // A minimized or closed window may never deliver a usable frame.
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.finish(.failure(NoteImageError.notAnImage))
        }
        stream.startCapture { [weak self] error in
            if let error { Task { @MainActor in self?.finish(.failure(error)) } }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in finish(.failure(error)) }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let image = Self.frame(from: sample) else { return }
        Task { @MainActor in finish(.success(image)) }
    }

    /// A static window may have pixels only in its first (.started) frame.
    nonisolated static func frame(from sample: CMSampleBuffer) -> CGImage? {
        guard sample.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int,
              status == SCFrameStatus.started.rawValue || status == SCFrameStatus.complete.rawValue,
              let buffer = sample.imageBuffer else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        return image
    }

    @concurrent static func png(_ image: CGImage) async throws -> Data {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw NoteImageError.notAnImage }
        return data
    }
}

extension DemoContent {
    /// A fictional slide, as a screenshot pasted into the notes would look.
    static func syntheticSlide() -> CGImage? {
        let width = 1600, height = 900
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(red: 0.96, green: 0.97, blue: 0.96, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 0.15, green: 0.41, blue: 0.32, alpha: 1); context.fill(CGRect(x: 120, y: 700, width: 900, height: 70))
        context.setFillColor(red: 0.6, green: 0.65, blue: 0.68, alpha: 1)
        for (row, length) in [1100, 980, 1200, 760].enumerated() { context.fill(CGRect(x: 120, y: 560 - row * 90, width: length, height: 34)) }
        context.setFillColor(red: 0.6, green: 0.29, blue: 0.18, alpha: 1); context.fill(CGRect(x: 1250, y: 140, width: 230, height: 330))
        return context.makeImage()
    }
}
