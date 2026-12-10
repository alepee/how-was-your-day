import HWYDCore
import SwiftUI

enum TrimCopy {
    static func duration(_ seconds: Double) -> String {
        let duration = Duration.seconds(seconds.rounded())
        return seconds < 60 ? duration.formatted(.units(allowed: [.seconds], width: .abbreviated))
            : duration.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    static func deadline(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

struct TrimAction: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    var iconOnly = false
    var body: some View {
        if !recording.isDemo, recording.state != .recording, recording.hasAudio, recording.duration >= 60 {
            let busy = model.work.jobs(for: recording.id).contains { $0.kind == .voice }
            if iconOnly {
                Button { model.beginTrim(recording) } label: {
                    Label("Raccourcir l’enregistrement…", systemImage: "scissors").labelStyle(.iconOnly)
                }.buttonStyle(StudioButtonStyle()).disabled(busy)
                    .help(busy ? "Un traitement des voix est en cours." : "Raccourcir l’enregistrement…")
            } else {
                Button("Raccourcir l’enregistrement…") { model.beginTrim(recording) }.disabled(busy)
            }
        }
        if !iconOnly, let expires = recording.trimExpiresAt, expires > Date() {
            Button("Rétablir l’enregistrement complet…") {
                if model.selectedID != recording.id { model.select(recording) }
                model.restoreCandidate = recording
            }
        }
    }
}

struct TrimMarkers: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let left = model.trimStart / recording.duration * width
            let right = model.trimEnd / recording.duration * width
            ZStack(alignment: .leading) {
                Canvas { context, size in
                    for rect in [CGRect(x: 0, y: 0, width: left, height: size.height),
                                 CGRect(x: right, y: 0, width: width - right, height: size.height)] where rect.width > 0 {
                        var clipped = context
                        clipped.clip(to: Path(rect))
                        clipped.fill(Path(rect), with: .color(Studio.surface.opacity(0.7)))
                        for x in stride(from: rect.minX - size.height, to: rect.maxX, by: 6) {
                            var hatch = Path()
                            hatch.move(to: CGPoint(x: x, y: size.height))
                            hatch.addLine(to: CGPoint(x: x + size.height, y: 0))
                            clipped.stroke(hatch, with: .color(Studio.muted.opacity(0.6)))
                        }
                    }
                }
                ForEach([true, false], id: \.self) { start in
                    Rectangle().fill(Studio.copper).frame(width: 3).frame(width: 18)
                        .contentShape(Rectangle()).offset(x: (start ? left : right) - 9)
                        .focusable()
                        .accessibilityLabel(start ? "Début de l’enregistrement" : "Fin de l’enregistrement")
                        .accessibilityValue(timeLabel(start ? model.trimStart : model.trimEnd))
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: move(start: start, forward: true, fast: false)
                            case .decrement: move(start: start, forward: false, fast: false)
                            @unknown default: break
                            }
                        }
                        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                            move(start: start, forward: press.key == .rightArrow, fast: press.modifiers.contains(.shift))
                            return .handled
                        }
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("trim-track"))
                            .onChanged { value in
                                let limit = start ? 0...(model.trimEnd - 10) : (model.trimStart + 10)...recording.duration
                                let time = max(limit.lowerBound, min(limit.upperBound, value.location.x / max(1, width) * recording.duration))
                                let snapped = recording.segments.isEmpty ? time : RecordingTrim.boundaries(in: recording)
                                    .filter(limit.contains).min { abs($0 - time) < abs($1 - time) }
                                if let snapped {
                                    if start { model.trimStart = snapped } else { model.trimEnd = snapped }
                                }
                            })
                }
            }.coordinateSpace(name: "trim-track")
        }
    }

    private func move(start: Bool, forward: Bool, fast: Bool) {
        let limits = start ? 0...(model.trimEnd - 10) : (model.trimStart + 10)...recording.duration
        let current = start ? model.trimStart : model.trimEnd
        let value: Double
        if recording.segments.isEmpty {
            let step: Double = fast ? 10 : 1
            value = max(limits.lowerBound, min(limits.upperBound, current + (forward ? step : -step)))
        } else {
            let choices = RecordingTrim.boundaries(in: recording).filter { limits.contains($0) && (forward ? $0 > current : $0 < current) }
            guard !choices.isEmpty else { return }
            let skip = min(fast ? 4 : 0, choices.count - 1)
            value = choices[forward ? skip : choices.count - 1 - skip]
        }
        if start { model.trimStart = value } else { model.trimEnd = value }
    }
}

struct TrimControls: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    @State private var confirming = false
    private var selection: RecordingTrim? {
        RecordingTrim(start: model.trimStart, end: model.trimEnd, in: recording)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Raccourcir l’enregistrement").bold()
                Text("Vous gardez \(TrimCopy.duration(model.trimEnd - model.trimStart)) sur \(TrimCopy.duration(recording.duration)).")
                    .foregroundStyle(Studio.muted)
                Spacer()
                HelpButton(text: String(localized: "Faites glisser les repères. Ils se placent entre deux passages pour ne couper aucune phrase."))
            }
            HStack {
                Button { model.play(at: model.trimStart, endingAt: min(model.trimStart + 5, model.trimEnd)) } label: {
                    Label("Début \(timeLabel(model.trimStart))", systemImage: "play.fill")
                }
                Button { model.play(at: max(model.trimStart, model.trimEnd - 5), endingAt: model.trimEnd) } label: {
                    Label("Fin \(timeLabel(model.trimEnd))", systemImage: "play.fill")
                }
                Spacer()
                Button("Annuler") { model.trimSessionID = nil }
                Button("Raccourcir…") { confirming = true }
                    .buttonStyle(StudioButtonStyle(primary: true, destructive: true, compact: true)).disabled(selection == nil)
            }.buttonStyle(StudioButtonStyle(compact: true))
        }.padding(12).background(Studio.surface, in: RoundedRectangle(cornerRadius: 9))
        .onExitCommand { model.trimSessionID = nil }
        .sheet(isPresented: $confirming) {
            if let selection {
                TrimConfirmation(recording: recording, selection: selection) { confirming = false }
            }
        }
    }
}

struct TrimConfirmation: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    let selection: RecordingTrim
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Raccourcir l’enregistrement ?").font(.headline)
            let passages = recording.heardSegments.sorted { $0.start < $1.start }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Studio.copper.opacity(0.35))
                    Rectangle().fill(Studio.mint).frame(width: geo.size.width * (selection.end - selection.start) / recording.duration)
                        .offset(x: geo.size.width * selection.start / recording.duration)
                }.clipShape(Capsule())
            }.frame(height: 7)
            Text("Vous gardez de \(timeLabel(selection.start)) à \(timeLabel(selection.end)).")
            Text("\(TrimCopy.duration(selection.start)) retirées au début, \(TrimCopy.duration(recording.duration - selection.end)) retirées à la fin.")
            if selection.start > 0, !passages.isEmpty {
                Text("Début").font(.caption.bold()).textCase(.uppercase)
                quote(passages.last { $0.end <= selection.start }, kept: false, fallback: selection.start)
                quote(passages.first(where: selection.contains), kept: true, fallback: selection.start)
            }
            if selection.end < recording.duration, !passages.isEmpty {
                Text("Fin").font(.caption.bold()).textCase(.uppercase)
                quote(passages.last(where: selection.contains), kept: true, fallback: selection.end)
                quote(passages.first { $0.start >= selection.end }, kept: false, fallback: selection.end)
            }
            if recording.transcriptState == .ready && !passages.contains(where: selection.contains) {
                Text("Aucune parole dans la partie gardée.").foregroundStyle(Studio.copper)
            }
            if let consent = recording.recordingConsentExcerpt, consent.lowerBound < selection.start || consent.upperBound > selection.end {
                Text("La coupe retire l’échange de consentement. Son badge disparaîtra.").foregroundStyle(Studio.copper)
            }
            if recording.segments.isEmpty && recording.transcriptState != .ready {
                if model.work.jobs(for: recording.id).contains(.transcription(session: recording.id)) {
                    Text("La transcription en cours continue sur la partie gardée.")
                }
                Text("Si vous rétablissez l’enregistrement complet, la partie manquante sera transcrite.")
            } else {
                Text("Le transcript garde ses passages, vos corrections et les noms des voix.")
            }
            Text("Vos notes sont conservées.")
            let expiry = model.trimDeadline(for: recording)
            Text("Les parties retirées seront effacées \(TrimCopy.deadline(expiry)). D’ici là, vous pouvez rétablir l’enregistrement complet.")
            if model.reviewingTrimSuggestion, recording.summaryProvenance?.structured.suggestedTrim == selection {
                Text("La synthèse est conservée : elle porte déjà sur la partie gardée.")
            } else if recording.summary != nil || model.work.jobs(for: recording.id).contains(.summary(session: recording.id)) {
                Text("La synthèse sera refaite.")
            }
            HStack { Spacer(); Button("Annuler") { close() }.buttonStyle(StudioButtonStyle())
                Button("Raccourcir") { close(); model.applyTrim(recording, selection: selection) }
                    .keyboardShortcut(.return, modifiers: .command).buttonStyle(StudioButtonStyle(primary: true, destructive: true))
            }
        }.padding(24).frame(width: 480)
    }

    private func quote(_ segment: TranscriptSegment?, kept: Bool, fallback: Double) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(kept ? String(localized: "Gardé") : String(localized: "Retiré")).foregroundStyle(kept ? Studio.mint : Studio.copper)
                .padding(.horizontal, 4)
                .background {
                    if !kept {
                        Canvas { context, size in
                            for x in stride(from: -size.height, to: size.width, by: 5) {
                                var line = Path()
                                line.move(to: .init(x: x, y: size.height))
                                line.addLine(to: .init(x: x + size.height, y: 0))
                                context.stroke(line, with: .color(Studio.copper.opacity(0.23)))
                            }
                        }
                    }
                }
            Text(timeLabel(segment?.start ?? fallback)).monospacedDigit()
            if let segment {
                Text([recording.speakers.first { $0.id == segment.speakerID }?.label, segment.text].compactMap { $0 }.joined(separator: " · ")).lineLimit(1).help(segment.text)
            }
        }.contentShape(Rectangle()).onTapGesture {
            if let segment { model.play(at: segment.start, endingAt: segment.end) }
        }
    }
}
