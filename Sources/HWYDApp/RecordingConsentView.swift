import SwiftUI
import HWYDCore

struct RecordingConsentReminder: View {
    var body: some View {
        Label("Demandez l’accord de chaque personne au début de l’enregistrement.", systemImage: "person.2.wave.2")
            .font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct RecordingConsentBadge: View {
    @EnvironmentObject var model: AppModel
    let recording: Recording
    let excerpt: ClosedRange<Double>
    let size: CGFloat
    let arrival: Bool
    var onHover: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let start = timeLabel(excerpt.lowerBound), end = timeLabel(excerpt.upperBound)
        let playing = model.playback.consentID == recording.id
        let canPlay = model.audio != nil && recording.hasRecordingConsentAudio
        let symbol = canPlay ? (playing ? "stop.fill" : "play.fill") : "checkmark"
        let progress = playing
            ? min(1, max(0, (model.playbackTime - excerpt.lowerBound) / (excerpt.upperBound - excerpt.lowerBound))) : nil
        let help = if !canPlay { String(localized: "Aucun fichier audio disponible pour cette session.") }
            else if playing { String(localized: "Arrêter l’extrait") }
            else { String(localized: "Écouter le consentement (\(start)–\(end)).") }
        Button { model.toggleRecordingConsentPlayback() } label: {
            ConsentStamp(symbol: symbol, time: start, progress: progress)
                .frame(width: size, height: size)
                .rotationEffect(.degrees(-11))
                .keyframeAnimator(initialValue: StampPose(), trigger: arrival) { stamp, pose in
                    stamp.opacity(pose.opacity).scaleEffect(pose.scale)
                } keyframes: { _ in
                    KeyframeTrack(\.opacity) {
                        MoveKeyframe(0)
                        LinearKeyframe(1, duration: reduceMotion ? 0.22 : 0.29)
                    }
                    KeyframeTrack(\.scale) {
                        MoveKeyframe(reduceMotion ? 1 : 1.65)
                        CubicKeyframe(reduceMotion ? 1 : 0.93, duration: 0.29)
                        CubicKeyframe(reduceMotion ? 1 : 1.02, duration: 0.10)
                        CubicKeyframe(1, duration: 0.09)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "Arrêter l’extrait" : "Consentement recueilli")
        .disabled(!canPlay)
        .onHover(perform: onHover)
        .help(help)
    }
}

private struct StampPose {
    var opacity = 1.0
    var scale = 1.0
}

/// A status mark inside a row whose primary action opens the session.
struct RecordingConsentMark: View {
    let recording: Recording

    var body: some View {
        if recording.recordingConsentExcerpt != nil {
            MiniConsentStamp()
                .frame(width: 15, height: 15)
                .rotationEffect(.degrees(-11))
                .accessibilityLabel("Consentement recueilli")
                .help("Consentement recueilli")
        }
    }
}
