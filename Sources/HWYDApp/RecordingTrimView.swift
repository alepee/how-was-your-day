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
        formatter.formattingContext = .middleOfSentence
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
        let passages = recording.heardSegments.sorted { $0.start < $1.start }
        let quoted = recording.transcriptState == .ready && !passages.isEmpty
        VStack(alignment: .leading, spacing: 14) {
            Text("Raccourcir l’enregistrement ?").font(.system(size: Studio.Size.heading, weight: .semibold))
            TrimBar(duration: recording.duration, selection: selection)
            Text(summary(quoted: quoted)).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
            if quoted {
                VStack(alignment: .leading, spacing: 4) {
                    if selection.start > 0 {
                        heading("Début")
                        quote(passages.last { $0.end <= selection.start }, kept: false, fallback: selection.start)
                        quote(passages.first(where: selection.contains), kept: true, fallback: selection.start)
                    }
                    if selection.end < recording.duration {
                        heading("Fin")
                        quote(passages.last(where: selection.contains), kept: true, fallback: selection.end)
                        quote(passages.first { $0.start >= selection.end }, kept: false, fallback: selection.end)
                    }
                }
            }
            if recording.transcriptState == .ready && !passages.contains(where: selection.contains) {
                warning("Aucune parole dans la partie gardée.")
            }
            if let consent = recording.recordingConsentExcerpt, consent.lowerBound < selection.start || consent.upperBound > selection.end {
                warning("La coupe retire l’échange de consentement. Son badge disparaîtra.")
            }
            consequences
            HStack { Spacer(); Button("Annuler") { close() }.buttonStyle(StudioButtonStyle())
                Button("Raccourcir") { close(); model.applyTrim(recording, selection: selection) }
                    .keyboardShortcut(.return, modifiers: .command).buttonStyle(StudioButtonStyle(primary: true, destructive: true))
            }
        }.font(.system(size: Studio.Size.body)).foregroundStyle(Studio.text)
        .padding(22).frame(width: 560).background(Studio.background)
    }

    /// One line: what is kept, then only the ends that lose something. Without quotes, the kept range replaces them.
    private func summary(quoted: Bool) -> String {
        let removedStart = selection.start, removedEnd = recording.duration - selection.end
        var parts = [quoted
            ? String(localized: "Vous gardez \(TrimCopy.duration(selection.end - selection.start)) sur \(TrimCopy.duration(recording.duration)).")
            : String(localized: "Vous gardez de \(timeLabel(selection.start)) à \(timeLabel(selection.end)).")]
        if removedStart >= 0.5 && removedEnd >= 0.5 {
            parts.append(String(localized: "\(TrimCopy.duration(removedStart)) retirées au début, \(TrimCopy.duration(removedEnd)) retirées à la fin."))
        } else if removedStart >= 0.5 {
            parts.append(String(localized: "\(TrimCopy.duration(removedStart)) retirées au début."))
        } else if removedEnd >= 0.5 {
            parts.append(String(localized: "\(TrimCopy.duration(removedEnd)) retirées à la fin."))
        }
        return parts.joined(separator: " ")
    }

    private var consequences: some View {
        let jobs = model.work.jobs(for: recording.id)
        var rows: [(String, String)] = []
        if recording.segments.isEmpty && recording.transcriptState != .ready {
            if jobs.contains(.transcription(session: recording.id)) {
                rows.append(("text.alignleft", String(localized: "La transcription en cours continue sur la partie gardée.")))
            }
            rows.append(("text.alignleft", String(localized: "Si vous rétablissez l’enregistrement complet, la partie manquante sera transcrite.")))
        } else {
            rows.append(("text.alignleft", String(localized: "Le transcript garde ses passages, vos corrections et les noms des voix.")))
        }
        if model.reviewingTrimSuggestion, recording.summaryProvenance?.structured.suggestedTrim == selection {
            rows.append(("sparkles", String(localized: "La synthèse est conservée : elle porte déjà sur la partie gardée.")))
        } else if recording.summary != nil || jobs.contains(.summary(session: recording.id)) {
            rows.append(("sparkles", String(localized: "La synthèse sera refaite.")))
        }
        rows.append(("note.text", String(localized: "Vos notes sont conservées.")))
        rows.append(("clock", String(localized: "Les parties retirées seront effacées \(TrimCopy.deadline(model.trimDeadline(for: recording))). D’ici là, vous pouvez rétablir l’enregistrement complet.")))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Rectangle().fill(Studio.line).frame(height: 1) }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: row.0).font(.system(size: Studio.Size.caption)).foregroundStyle(Studio.muted).frame(width: 14)
                    Text(row.1).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.padding(.vertical, 9)
            }
        }.padding(.horizontal, 14).padding(.vertical, 4).background(Studio.surface, in: RoundedRectangle(cornerRadius: 9))
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.system(size: Studio.Size.caption, weight: .medium)).tracking(1.5).textCase(.uppercase)
            .foregroundStyle(Studio.muted).padding(.top, 6)
    }

    private func warning(_ text: LocalizedStringKey) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Studio.copper).fixedSize(horizontal: false, vertical: true)
    }

    private func quote(_ segment: TranscriptSegment?, kept: Bool, fallback: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(kept ? String(localized: "Gardé") : String(localized: "Retiré"))
                .font(.system(size: Studio.Size.caption, weight: .medium)).foregroundStyle(kept ? Studio.mint : Studio.copper)
                .lineLimit(1).fixedSize().frame(minWidth: 52, alignment: .leading)
            Text(timeLabel(segment?.start ?? fallback)).font(.system(size: Studio.Size.caption)).monospacedDigit()
                .foregroundStyle(Studio.muted).frame(width: 50, alignment: .leading)
            if let segment {
                if let speaker = recording.speakers.first(where: { $0.id == segment.speakerID })?.label {
                    Text(verbatim: speaker).fontWeight(.medium).lineLimit(1).fixedSize()
                }
                Text(String(localized: "« \(segment.text) »")).foregroundStyle(kept ? Studio.text : Studio.muted)
                    .lineLimit(1).truncationMode(.tail).help(segment.text)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7).padding(.horizontal, 10)
        .background { kept ? AnyView(Studio.surface) : AnyView(Hatching(color: Studio.muted.opacity(0.22)).background(Studio.inset)) }
        .overlay(alignment: .leading) { Rectangle().fill(kept ? Studio.mint : Studio.copper).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle()).onTapGesture {
            if let segment { model.play(at: segment.start, endingAt: segment.end) }
        }
    }
}

/// The whole recording in miniature: the kept part in mint, the removed parts hatched as on the tracks.
private struct TrimBar: View {
    let duration: Double
    let selection: RecordingTrim
    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / max(duration, 1)
            ZStack(alignment: .leading) {
                Hatching(color: Studio.muted.opacity(0.5)).background(Studio.inset)
                Rectangle().fill(Studio.mint).frame(width: scale * (selection.end - selection.start)).offset(x: scale * selection.start)
            }
        }.frame(height: 8).clipShape(Capsule()).accessibilityHidden(true)
    }
}

/// Diagonal lines that mark removed audio.
private struct Hatching: View {
    let color: Color
    var body: some View {
        Canvas { context, size in
            for x in stride(from: -size.height, to: size.width, by: 5) {
                var line = Path()
                line.move(to: .init(x: x, y: size.height))
                line.addLine(to: .init(x: x + size.height, y: 0))
                context.stroke(line, with: .color(color), lineWidth: 1)
            }
        }
    }
}
