import HWYDCore
import SwiftUI

struct TrimAction: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    var iconOnly = false
    var body: some View {
        if !recording.isDemo, recording.state != .recording, !recording.audioChunks.isEmpty, recording.duration >= 60 {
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
                Text("Vous gardez \(timeLabel(model.trimEnd - model.trimStart)) sur \(timeLabel(recording.duration)).")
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
            if selection.start > 0, !passages.isEmpty {
                quote(passages.last { $0.end <= selection.start }, kept: false, fallback: selection.start)
                quote(passages.first(where: selection.contains), kept: true, fallback: selection.start)
            }
            if selection.end < recording.duration, !passages.isEmpty {
                quote(passages.last(where: selection.contains), kept: true, fallback: selection.end)
                quote(passages.first { $0.start >= selection.end }, kept: false, fallback: selection.end)
            }
            if !passages.isEmpty && !passages.contains(where: selection.contains) {
                Text("Aucune parole dans la partie gardée.").foregroundStyle(Studio.copper)
            }
            Text("Le transcript garde ses passages, vos corrections et les noms des voix.")
            Text("Vos notes sont conservées.")
            let expiry = recording.trimExpiresAt ?? Date().addingTimeInterval(24 * 3600)
            Text("Les parties retirées seront effacées le \(expiry.formatted(date: .abbreviated, time: .shortened)). D’ici là, vous pouvez rétablir l’enregistrement complet.")
            if model.reviewingTrimSuggestion, recording.summaryProvenance?.structured.suggestedTrim == selection {
                Text("La synthèse est conservée : elle porte déjà sur la partie gardée.")
            } else if recording.summary != nil || model.work.jobs(for: recording.id).contains(.summary(session: recording.id)) {
                Text("La synthèse sera refaite.")
            }
            HStack { Spacer(); Button("Annuler") { close() }
                Button("Raccourcir") { close(); model.applyTrim(recording, selection: selection) }
                    .keyboardShortcut(.return, modifiers: .command).buttonStyle(StudioButtonStyle(primary: true, destructive: true))
            }
        }.padding(24).frame(width: 480)
    }

    private func quote(_ segment: TranscriptSegment?, kept: Bool, fallback: Double) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(kept ? "Gardé" : "Retiré").foregroundStyle(kept ? Studio.mint : Studio.muted)
            Text(timeLabel(segment?.start ?? fallback)).monospacedDigit()
            if let segment {
                Text([recording.speakers.first { $0.id == segment.speakerID }?.label, segment.text].compactMap { $0 }.joined(separator: " · ")).lineLimit(1).help(segment.text)
            }
        }.contentShape(Rectangle()).onTapGesture {
            if let segment { model.play(at: segment.start, endingAt: segment.end) }
        }
    }
}
