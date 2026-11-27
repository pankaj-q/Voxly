import SwiftUI

struct FloatingHUDView: View {
    let coordinator: FlowCoordinator

    var body: some View {
        Group {
            switch coordinator.phase {
            case .idle:
                EmptyView()

            case .listening(let handsFree):
                waveformCard(handsFree: handsFree)

            case .transcribing, .polishing:
                transcribingCard

            case .notice(let message, let isError):
                noticeCard(message: message, isError: isError)
            }
        }
        .padding(14)
        .animation(.spring(response: 0.22, dampingFraction: 0.85), value: coordinator.phase)
    }

    private func waveformCard(handsFree: Bool) -> some View {
        let bars = coordinator.audioRecorder.waveformBars
        let peak = Double(bars.max() ?? 0.1)
        let lowAccent = Color(red: 0.22, green: 0.85, blue: 1.0)
        let midAccent = handsFree
            ? Color(red: 0.42, green: 0.56, blue: 1.0)
            : Color(red: 0.48, green: 0.46, blue: 1.0)
        let highAccent = Color(red: 0.72, green: 0.38, blue: 1.0)

        return SpectrumWaveformView(
            bars: bars,
            lowColor: lowAccent,
            midColor: midAccent,
            highColor: highAccent
        )
        .frame(width: 156, height: 34)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            rectangularBackground(
                glowColor: lowAccent.opacity(0.28 + peak * 0.35),
                borderColors: [lowAccent.opacity(0.65), highAccent.opacity(0.55)]
            )
        )
    }

    private var transcribingCard: some View {
        let lowAccent = Color(red: 0.35, green: 0.72, blue: 1.0)
        let highAccent = Color(red: 0.72, green: 0.44, blue: 1.0)

        return TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let shimmerBars = (0..<24).map { idx -> Float in
                let phase = t * 5.2 - Double(idx) * 0.28
                return Float(0.22 + 0.45 * (0.5 + 0.5 * sin(phase)))
            }
            SpectrumWaveformView(
                bars: shimmerBars,
                lowColor: lowAccent.opacity(0.85),
                midColor: Color(red: 0.52, green: 0.56, blue: 1.0).opacity(0.85),
                highColor: highAccent.opacity(0.85)
            )
            .frame(width: 156, height: 34)
        }
        .padding(.horizontal, 16)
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

private struct SpectrumWaveformView: View {
    let bars: [Float]
    let lowColor: Color
    let midColor: Color
    let highColor: Color

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(bars.enumerated()), id: \.offset) { idx, level in
                let fraction = Double(idx) / Double(max(1, bars.count - 1))
                let barColor = colorForFrequencyFraction(fraction)
                let barHeight = max(4.0, min(32.0, CGFloat(level) * 32.0))

                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(barColor)
                    .frame(width: 3.5, height: barHeight)
                    .shadow(color: barColor.opacity(Double(level) * 0.65), radius: 4)
            }
        }
        .animation(.linear(duration: 0.05), value: bars)
    }

    private func colorForFrequencyFraction(_ fraction: Double) -> Color {
        if fraction < 0.35 {
            return lowColor
        } else if fraction < 0.7 {
            return midColor
        } else {
            return highColor
        }
    }
}
