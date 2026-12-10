import SwiftUI
import HWYDCore

struct SessionPlayerView: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    var highlightedTrim: RecordingTrim?
    @State private var scrubTime: Double?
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
        // Keyboard path once the player has focus: arrows move both tracks by 5 s.
        .focusable(hasAudio)
        .onKeyPress(.leftArrow) { guard model.trimSessionID == nil else { return .ignored }; seek(by: -5); return .handled }
        .onKeyPress(.rightArrow) { guard model.trimSessionID == nil else { return .ignored }; seek(by: 5); return .handled }
    }
    private func player(excerpt: ClosedRange<Double>?, trailingInset: CGFloat) -> some View {
        let showExcerpt = stampHovered || playingConsent
        let end = playingConsent ? excerpt?.upperBound : nil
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
                    track(.mic, label: String(localized: "Micro"), icon: "mic", color: Studio.mint, excerpt: showExcerpt ? excerpt : nil)
                    track(.system, label: String(localized: "Système"), icon: "speaker.wave.2", color: Studio.muted, excerpt: showExcerpt ? excerpt : nil)
                }
                .overlay {
                    if let erasedLabel {
                        Label(erasedLabel, systemImage: "waveform.slash")
                            .font(.system(size: Studio.Size.caption, weight: .medium)).foregroundStyle(Studio.text)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Studio.surface, in: Capsule()).overlay(Capsule().strokeBorder(Studio.line))
                            .padding(.leading, 26)
                            .accessibilityHidden(true)
                    }
                }
                // Assistive technologies adjust the position here, in 5 s steps.
                VStack(alignment: .trailing, spacing: 2) {
                    if erasedLabel == nil { Text(timeLabel(position)).foregroundStyle(Studio.text) }
                    Text(timeLabel(end ?? recording.duration)).foregroundStyle(end == nil ? Studio.muted : Studio.copper)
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
    private func track(_ source: AudioSource, label: String, icon: String, color: Color, excerpt: ClosedRange<Double>?) -> some View {
        let available = hasAudio && recording.audioChunks.contains { $0.source == source }
        let audible = model.isTrackAudible(source)
        return HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(erasedLabel == nil ? color : Studio.muted).frame(width: 18).help(label).accessibilityHidden(true)
            if erasedLabel == nil { HStack(spacing: 4) {
                trackButton("S", help: String(localized: "Solo"), label: label, active: model.soloTracks.contains(source)) { model.toggleSolo(source) }
                trackButton("M", help: String(localized: "Muet"), label: label, active: model.mutedTracks.contains(source)) { model.toggleMute(source) }
            }.disabled(!available || playingConsent) }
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
                        Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in scrubTime = min(1, max(0, value.location.x / max(1, geo.size.width))) * recording.duration }
                            .onEnded { _ in if let target = scrubTime { model.seekPlayback(to: target); scrubTime = nil } })
                    }.allowsHitTesting(available)
                }
                .overlay {
                    if model.trimSessionID == recording.id { TrimMarkers(recording: recording) }
                }
                .contextMenu { TrimAction(recording: recording) }
                .accessibilityLabel("Forme d’onde \(label)")
        }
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
    private func trackButton(_ title: String, help: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: Studio.Size.caption, weight: .semibold)).frame(width: 26, height: 20)
                .foregroundStyle(active ? Studio.onAccent : Studio.muted)
                .background(active ? Studio.mint : Studio.inset, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(RoundedRectangle(cornerRadius: 4))
        }.buttonStyle(.plain).help("\(help) : \(label)")
            .accessibilityLabel("\(help) \(label)").accessibilityValue(active ? "Activé" : "Désactivé")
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
