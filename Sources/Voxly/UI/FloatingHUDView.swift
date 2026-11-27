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

            case .transcribing, .polishing:
                transcribingCard

            case .notice(let message, let isError):
                noticeCard(message: message, isError: isError)
            }
        }
        .padding(14)
        .animation(.spring(response: 0.22, dampingFraction: 0.85), value: coordinator.phase)
    }

    @ViewBuilder
    private func listeningCard(handsFree: Bool) -> some View {
        let bars = coordinator.audioRecorder.fiveBandLevels
        let peak = Double(bars.max() ?? 0.12)
        let lowAccent = Color(red: 0.22, green: 0.85, blue: 1.0)
        let midAccent = handsFree
            ? Color(red: 0.42, green: 0.56, blue: 1.0)
            : Color(red: 0.48, green: 0.46, blue: 1.0)
        let highAccent = Color(red: 0.72, green: 0.38, blue: 1.0)

        switch coordinator.settings.recordingIndicatorStyle {
        case .waveform5:
            FiveBarWaveformView(
                bars: bars,
                lowColor: lowAccent,
                midColor: midAccent,
                highColor: highAccent
            )
            .frame(width: 72, height: 34)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(
                rectangularBackground(
                    glowColor: lowAccent.opacity(0.32 + peak * 0.38),
                    borderColors: [lowAccent.opacity(0.7), highAccent.opacity(0.6)]
                )
            )

        case .glowingOrb:
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [lowAccent, midAccent, highAccent.opacity(0.4)],
                            center: .center,
                            startRadius: 2,
                            endRadius: 18
                        )
                    )
                    .frame(width: 18 + peak * 10, height: 18 + peak * 10)
                    .shadow(color: lowAccent.opacity(0.7 + peak * 0.3), radius: 8 + peak * 10)
            }
            .frame(width: 44, height: 34)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                rectangularBackground(
                    glowColor: lowAccent.opacity(0.35 + peak * 0.4),
                    borderColors: [lowAccent.opacity(0.7), highAccent.opacity(0.6)]
                )
            )

        case .pulseBar:
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [lowAccent, midAccent, highAccent],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 48 + peak * 42, height: 8 + peak * 4)
                .shadow(color: lowAccent.opacity(0.75), radius: 8 + peak * 8)
                .frame(width: 96, height: 24)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    rectangularBackground(
                        glowColor: lowAccent.opacity(0.35 + peak * 0.35),
                        borderColors: [lowAccent.opacity(0.7), highAccent.opacity(0.6)]
                    )
                )
        }
    }

    private var transcribingCard: some View {
        let lowAccent = Color(red: 0.35, green: 0.72, blue: 1.0)
        let highAccent = Color(red: 0.72, green: 0.44, blue: 1.0)

        return TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let shimmerBars = (0..<5).map { idx -> Float in
                let phase = t * 6.0 - Double(idx) * 0.65
                return Float(0.24 + 0.48 * (0.5 + 0.5 * sin(phase)))
            }
            FiveBarWaveformView(
                bars: shimmerBars,
                lowColor: lowAccent.opacity(0.85),
                midColor: Color(red: 0.52, green: 0.56, blue: 1.0).opacity(0.85),
                highColor: highAccent.opacity(0.85)
            )
            .frame(width: 72, height: 34)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            rectangularBackground(
                glowColor: highAccent.opacity(0.32),
                borderColors: [lowAccent.opacity(0.5), highAccent.opacity(0.5)]
            )
        )
    }

    private func noticeCard(message: String, isError: Bool) -> some View {
        let tint = isError ? Color.orange : Color.green

        return Text(message)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.95))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                rectangularBackground(
                    glowColor: tint.opacity(0.25),
                    borderColors: [tint.opacity(0.6), tint.opacity(0.35)]
                )
            )
    }

    private func rectangularBackground(glowColor: Color, borderColors: [Color]) -> some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(red: 0.06, green: 0.08, blue: 0.13).opacity(0.95))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: borderColors,
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 1.25
                    )
            )
            .shadow(color: glowColor, radius: 14, x: 0, y: 0)
            .shadow(color: .black.opacity(0.45), radius: 12, x: 0, y: 5)
    }
}

private struct FiveBarWaveformView: View {
    let bars: [Float]
    let lowColor: Color
    let midColor: Color
    let highColor: Color

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            ForEach(Array(bars.prefix(5).enumerated()), id: \.offset) { idx, level in
                let barColor = colorForBarIndex(idx)
                let barHeight = max(6.0, min(32.0, CGFloat(level) * 32.0))

                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(barColor)
                    .frame(width: 6.5, height: barHeight)
                    .shadow(color: barColor.opacity(Double(level) * 0.75), radius: 5)
            }
        }
        .animation(.linear(duration: 0.05), value: bars)
    }

    private func colorForBarIndex(_ index: Int) -> Color {
        switch index {
        case 0, 1: return lowColor
        case 2: return midColor
        default: return highColor
        }
    }
}
