import SwiftUI
import HWYDCore

struct SessionPlayerView: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    var highlightedTrim: RecordingTrim?
    @State private var scrubTime: Double?
    @State private var hoveredEvidenceBand: Int?
    @State private var stampHovered = false
    @State private var stampArrival = false
    @State private var compactStamp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var position: Double { scrubTime ?? model.playbackTime }
    private var hasAudio: Bool { recording.hasAudio }
    /// Set once the audio was erased: the waveform stays, dimmed, with what happened and when.
    private var erasedLabel: String? {
        recording.audioErasedAt.map { String(localized: "Audio effacé le \($0.formatted(.dateTime.day().month(.wide)))") }
    }

    private var playingConsent: Bool { model.playback.consentID == recording.id }
    private var activeEvidence: EvidencePlayback? {
        guard model.trimSessionID != recording.id, !playingConsent,
              let active = model.playback.evidence, active.recordingID == recording.id else { return nil }
        return active
    }
    private var previewEvidence: EvidencePreview? {
        guard model.trimSessionID != recording.id, !playingConsent,
              let preview = model.playback.evidencePreview, preview.recordingID == recording.id else { return nil }
        return preview
    }

    var body: some View {
        let excerpt = recording.recordingConsentExcerpt
        Group {
            if let excerpt {
                let stampSize: CGFloat = compactStamp ? 74 : 96
                player(excerpt: excerpt, trailingInset: stampSize / 2)
                    .keyframeAnimator(initialValue: CGFloat.zero, trigger: stampArrival) { player, offset in
                        player.offset(y: offset)
                    } keyframes: { _ in
                        CubicKeyframe(reduceMotion ? 0 : 1.5, duration: 0.29)
                        CubicKeyframe(0, duration: 0.19)
                    }
                    .padding(.trailing, stampSize / 2)
                    .frame(minHeight: stampSize)
                    .overlay(alignment: .trailing) {
                        RecordingConsentBadge(recording: recording, excerpt: excerpt, size: stampSize,
                                              arrival: stampArrival) { stampHovered = $0 }
                    }
                    .task(id: recording.id) {
                        stampHovered = false
                        if model.markConsentStampSeen(recording.id) { stampArrival.toggle() }
                    }
            } else {
                player(excerpt: nil, trailingInset: 0)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 640 } action: { compactStamp = $0 }
        .onChange(of: excerpt) {
            if playingConsent { model.stopPlayback() }
        }
        .onChange(of: activeEvidence?.key) { _, _ in
            hoveredEvidenceBand = nil
        }
        // Keyboard path once the player has focus: arrows move both tracks by 5 s.
        .focusable(hasAudio)
        .onKeyPress(.leftArrow) { guard model.trimSessionID == nil else { return .ignored }; seek(by: -5); return .handled }
        .onKeyPress(.rightArrow) { guard model.trimSessionID == nil else { return .ignored }; seek(by: 5); return .handled }
    }
    private func player(excerpt: ClosedRange<Double>?, trailingInset: CGFloat) -> some View {
        let showExcerpt = stampHovered || playingConsent
        let evidenceEnd = activeEvidence?.currentEntry?.to
        let end = playingConsent ? excerpt?.upperBound : evidenceEnd
        let endColor: Color = playingConsent ? Studio.copper : (evidenceEnd != nil ? Studio.mint : Studio.muted)
        let mainPlaying = model.isPlaying && !playingConsent
        return VStack(spacing: 8) {
            HStack(spacing: 12) {
                if let erasedLabel {
                    Image(systemName: "waveform.slash")
                        .font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted)
                        .frame(width: 34, height: 34).background(Studio.inset, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Studio.line))
                        .help(erasedLabel)
                        .accessibilityLabel(erasedLabel + ". " + String(localized: "Le transcript, les notes et la synthèse sont conservés."))
                } else {
                Button { model.togglePlayback() } label: {
                    Image(systemName: mainPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: Studio.Size.body)).foregroundStyle(Studio.onAccent)
                        .frame(width: 34, height: 34).background(Studio.mint, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).disabled(!hasAudio).opacity(hasAudio ? 1 : 0.4)
                    .accessibilityLabel(mainPlaying ? "Mettre en pause" : "Lire les pistes")
                }
                VStack(spacing: 5) {
                    track(.mic, label: String(localized: "Micro"), icon: "mic", mutedIcon: "mic.slash", color: Studio.mint, excerpt: showExcerpt ? excerpt : nil)
                    track(.system, label: String(localized: "Système"), icon: "speaker.wave.2", mutedIcon: "speaker.slash", color: Studio.muted, excerpt: showExcerpt ? excerpt : nil)
                }
                .overlay {
                    if let erasedLabel {
                        Label(erasedLabel, systemImage: "waveform.slash")
                            .font(.system(size: Studio.Size.caption, weight: .medium)).foregroundStyle(Studio.text)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Studio.surface, in: Capsule()).overlay(Capsule().strokeBorder(Studio.line))
                            .padding(.leading, 32)
                            .accessibilityHidden(true)
                    }
                }
                // Assistive technologies adjust the position here, in 5 s steps.
                VStack(alignment: .trailing, spacing: 2) {
                    if erasedLabel == nil { Text(timeLabel(position)).foregroundStyle(Studio.text) }
                    Text(timeLabel(end ?? recording.duration)).foregroundStyle(endColor)
                }.font(.system(size: Studio.Size.caption, design: .monospaced))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Position de lecture")
                    .accessibilityValue("\(timeLabel(position)) sur \(timeLabel(end ?? recording.duration))")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: seek(by: 5)
                        case .decrement: seek(by: -5)
                        @unknown default: break
                        }
                    }
            }
            if let error = model.waveformError { Text(error).font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted) }
        }.padding(12).padding(.trailing, trailingInset).background(Studio.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(model.trimSessionID == recording.id ? Studio.copper : Studio.line.opacity(0.6)))
            .padding(.vertical, 4)
    }
    private func seek(by delta: Double) {
        guard hasAudio else { return }
        model.seekPlayback(to: min(recording.duration, max(0, model.playbackTime + delta)))
    }
    private func track(_ source: AudioSource, label: String, icon: String, mutedIcon: String, color: Color, excerpt: ClosedRange<Double>?) -> some View {
        let available = hasAudio && recording.audioChunks.contains { $0.source == source }
        let audible = model.isTrackAudible(source)
        return HStack(spacing: 8) {
            if erasedLabel != nil {
                Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Studio.muted).frame(width: 24, height: 24).help(label).accessibilityHidden(true)
            } else {
                TrackMuteButton(icon: icon, mutedIcon: mutedIcon, label: label, color: color, muted: !audible) { model.toggleMute(source) }
                    .disabled(!available || playingConsent)
            }
            ZStack {
                TrackWaveform(peaks: model.trackEnvelopes[source]?.peaks ?? [], progress: erasedLabel == nil ? position / max(recording.duration, 1) : 0,
                              color: erasedLabel == nil ? color : Studio.muted)
                    .opacity(erasedLabel != nil ? 0.5 : audible ? 1 : 0.25)
                if model.trackEnvelopes[source] == nil && erasedLabel == nil {
                    Text(available ? (model.waveformLoading ? "Calcul de la forme d’onde…" : "Forme d’onde indisponible") : "Aucune piste audio")
                        .font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted)
                }
            }.frame(height: 28).frame(maxWidth: .infinity)
                .background(Studio.inset, in: RoundedRectangle(cornerRadius: 5))
                .overlay {
                    let active = activeEvidence
                    let preview = previewEvidence
                    if let preview, preview.spans != active?.spans, available || (erasedLabel != nil && model.trackEnvelopes[source] != nil) {
                        evidencePreviewBands(preview.spans)
                    }
                    if available, let active {
                        evidenceActiveBands(active)
                    }
                    if available, let excerpt { consentBand(excerpt) }
                    if let highlightedTrim {
                        Canvas { context, size in
                            for span in [0...highlightedTrim.start, highlightedTrim.end...recording.duration] where span.lowerBound < span.upperBound {
                                let rect = CGRect(x: size.width * span.lowerBound / recording.duration, y: 1,
                                                  width: size.width * (span.upperBound - span.lowerBound) / recording.duration, height: size.height - 2)
                                context.stroke(Path(rect), with: .color(Studio.copper), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                            }
                        }.allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .leading) {
                    if erasedLabel == nil { GeometryReader { geo in
                        Rectangle().fill(Studio.text.opacity(0.65)).frame(width: 1)
                            .offset(x: geo.size.width * min(1, max(0, position / max(1, recording.duration))))
                    }.allowsHitTesting(false) }
                }
                .overlay {
                    GeometryReader { geo in
                        let activeBands = activeEvidence.map {
                            WaveformBand.layout(spans: $0.spans, duration: max(recording.duration, 1), width: geo.size.width)
                        } ?? []
                        Color.clear.contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    hoveredEvidenceBand = activeBands.isEmpty ? nil : WaveformBand.hitTest(x: location.x, in: activeBands)
                                case .ended:
                                    hoveredEvidenceBand = nil
                                }
                            }
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    if !activeBands.isEmpty, abs(value.translation.width) < 4,
                                       WaveformBand.hitTest(x: value.startLocation.x, in: activeBands) != nil {
                                        return
                                    }
                                    scrubTime = min(1, max(0, value.location.x / max(1, geo.size.width))) * recording.duration
                                }
                                .onEnded { value in
                                    if abs(value.translation.width) < 4,
                                       let bandIndex = WaveformBand.hitTest(x: value.location.x, in: activeBands) {
                                        scrubTime = nil
                                        model.jumpToEvidencePassage(at: bandIndex)
                                        return
                                    }
                                    let target = scrubTime ?? min(1, max(0, value.location.x / max(1, geo.size.width))) * recording.duration
                                    scrubTime = nil
                                    model.seekPlayback(to: target)
                                })
                    }.allowsHitTesting(available)
                }
                .overlay {
                    if model.trimSessionID == recording.id { TrimMarkers(recording: recording) }
                }
                .contextMenu { TrimAction(recording: recording) }
                .accessibilityLabel("Forme d’onde \(label)")
        }
    }
    private func evidencePreviewBands(_ spans: [VoiceSpan]) -> some View {
        Canvas { context, size in
            let bands = WaveformBand.layout(spans: spans, duration: max(recording.duration, 1), width: size.width)
            for band in bands {
                let rect = CGRect(x: band.visualMinX, y: 1, width: band.visualWidth, height: size.height - 2)
                let path = Path(roundedRect: rect, cornerRadius: 2)
                context.fill(path, with: .color(Studio.mint.opacity(0.14)))
                context.stroke(path, with: .color(Studio.mint.opacity(0.65)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    private func evidenceActiveBands(_ active: EvidencePlayback) -> some View {
        Canvas { context, size in
            let bands = WaveformBand.layout(spans: active.spans, duration: max(recording.duration, 1), width: size.width)
            for band in bands {
                let isCurrent = band.index == active.currentIndex
                let isHovered = band.index == hoveredEvidenceBand
                let rect = CGRect(x: band.visualMinX, y: 1, width: band.visualWidth, height: size.height - 2)
                let path = Path(roundedRect: rect, cornerRadius: 2)
                let fillOpacity: Double = isCurrent ? (isHovered ? 0.34 : 0.26) : (isHovered ? 0.24 : 0.12)
                let strokeOpacity: Double = isCurrent ? 1.0 : (isHovered ? 0.85 : 0.45)
                context.fill(path, with: .color(Studio.mint.opacity(fillOpacity)))
                context.stroke(path, with: .color(Studio.mint.opacity(strokeOpacity)), lineWidth: isCurrent ? 1.5 : 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    private func consentBand(_ excerpt: ClosedRange<Double>) -> some View {
        Canvas { context, size in
            let duration = max(recording.duration, 1)
            let start = size.width * excerpt.lowerBound / duration
            let end = size.width * excerpt.upperBound / duration
            let bandWidth = min(size.width, max(3, end - start))
            let rect = CGRect(x: min(start, size.width - bandWidth), y: 1, width: bandWidth, height: size.height - 2)
            let band = Path(roundedRect: rect, cornerRadius: 2)
            context.fill(band, with: .color(Studio.copper.opacity(0.25)))
            context.stroke(band, with: .color(Studio.copper), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TrackMuteButton: View {
    let icon: String
    let mutedIcon: String
    let label: String
    let color: Color
    let muted: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    private var actionLabel: String {
        muted ? String(localized: "Rétablir la piste \(label)") : String(localized: "Couper la piste \(label)")
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: muted ? mutedIcon : icon)
                .font(.system(size: 12))
                .foregroundStyle(muted ? Studio.muted.opacity(0.65) : color)
                .frame(width: 24, height: 24)
                .background(hovering && isEnabled ? Studio.inset : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering = $0 }
        .help(actionLabel)
        .accessibilityLabel(actionLabel)
    }
}

struct TrackWaveform: View {
    let peaks: [Float]
    var progress: Double
    var color: Color
    var body: some View {
        Canvas { context, size in
            guard !peaks.isEmpty else { return }
            let bars = max(1, min(peaks.count, Int(size.width / 3)))
            for bar in 0..<bars {
                let first = bar * peaks.count / bars
                let last = max(first + 1, (bar + 1) * peaks.count / bars)
                let peak = peaks[first..<last].max() ?? 0
                // Square root gives quiet speech visibility; silence stays on the baseline.
                let height = max(1, min(1, sqrt(Double(peak))) * (size.height - 6))
                let x = Double(bar) * size.width / Double(bars)
                let rect = CGRect(x: x, y: (size.height - height) / 2, width: 2, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color.opacity(Double(bar) / Double(bars) <= progress ? 0.95 : 0.38)))
            }
        }.padding(.horizontal, 4).accessibilityHidden(true)
    }
}
