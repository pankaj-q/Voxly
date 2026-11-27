import SwiftUI

struct FloatingHUDView: View {
    let coordinator: FlowCoordinator

    var body: some View {
        Group {
            switch coordinator.phase {
            case .idle:
                EmptyView()

            case .listening(let handsFree):
                listeningCard(handsFree: handsFree)

            case .transcribing:
                processingCard(label: "Transcribing…", icon: "sparkles")

            case .polishing:
                processingCard(label: "Polishing…", icon: "wand.and.stars")

            case .notice(let message, let isError):
                noticeCard(message: message, isError: isError)
            }
        }
        .padding(14)
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: coordinator.phase)
    }

    private func listeningCard(handsFree: Bool) -> some View {
        let energy = Double(coordinator.audioRecorder.waveformBars.last ?? 0.2)
        let accentStart = Color(red: 0.22, green: 0.82, blue: 1.0)
        let accentEnd = handsFree
            ? Color(red: 0.45, green: 0.55, blue: 1.0)
            : Color(red: 0.56, green: 0.36, blue: 1.0)

        return HStack(spacing: 12) {
            // Glowing rectangular icon badge
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentStart, accentEnd],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 36, height: 36)
                    .shadow(color: accentStart.opacity(0.55 + energy * 0.4), radius: 8 + energy * 8)

                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(.white.opacity(0.45), lineWidth: 1)
                    .frame(width: 36, height: 36)

                Image(systemName: "mic.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .scaleEffect(1.0 + energy * 0.14)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(handsFree ? "Listening • Hands-Free" : "Listening")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))

                    // Subtle glowing status pulse
                    Circle()
                        .fill(accentStart)
                        .frame(width: 6, height: 6)
                        .shadow(color: accentStart, radius: 4 + energy * 4)
                }

                GlowingWaveformBars(
                    bars: coordinator.audioRecorder.waveformBars,
                    startColor: accentStart,
                    endColor: accentEnd
                )
                .frame(width: 116, height: 14)
            }

            if handsFree {
                HStack(spacing: 6) {
                    Button {
                        coordinator.finishRecording()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(accentStart)
                    }
                    .buttonStyle(.plain)
                    .help("Finish & Paste")

                    Button {
                        coordinator.cancelActiveRecording()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                    .help("Cancel (Esc)")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            rectangularBackground(
                glowColor: accentStart.opacity(0.35 + energy * 0.25),
                borderColors: [accentStart.opacity(0.7), accentEnd.opacity(0.6)]
            )
        )
    }

    private func processingCard(label: String, icon: String) -> some View {
        let accentStart = Color(red: 0.42, green: 0.65, blue: 1.0)
        let accentEnd = Color(red: 0.68, green: 0.44, blue: 1.0)

        return HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentStart.opacity(0.85), accentEnd.opacity(0.85)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 32, height: 32)
                    .shadow(color: accentEnd.opacity(0.5), radius: 8)

                ProgressView()
                    .controlSize(.small)
                    .colorScheme(.dark)
            }

            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.94))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            rectangularBackground(
                glowColor: accentEnd.opacity(0.28),
                borderColors: [accentStart.opacity(0.5), accentEnd.opacity(0.5)]
            )
        )
    }

    private func noticeCard(message: String, isError: Bool) -> some View {
        let tint = isError ? Color.orange : Color.green

        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint.opacity(0.2))
                    .frame(width: 28, height: 28)
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(tint)
            }

            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            rectangularBackground(
                glowColor: tint.opacity(0.25),
                borderColors: [tint.opacity(0.55), tint.opacity(0.3)]
            )
        )
    }

    private func rectangularBackground(glowColor: Color, borderColors: [Color]) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color(red: 0.06, green: 0.08, blue: 0.13).opacity(0.95))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: borderColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.25
                    )
            )
            .shadow(color: glowColor, radius: 14, x: 0, y: 0)
            .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 6)
    }
}

private struct GlowingWaveformBars: View {
    let bars: [Float]
    let startColor: Color
    let endColor: Color

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(Array(bars.enumerated()), id: \.offset) { idx, level in
                let centerBoost: Float = (idx >= 5 && idx <= 14) ? 1.15 : 0.85
                let h = max(3.0, min(14.0, CGFloat(level * centerBoost) * 14.0))
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [startColor, endColor],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                    )
                    .frame(width: 3.2, height: h)
            }
        }
    }
}
