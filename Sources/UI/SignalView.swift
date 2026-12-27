import SwiftUI

struct SignalView: View {
    let title: String
    let symbol: String
    let reading: StreamReading
    let color: Color

    private var hasAudio: Bool { reading.rate > 0 }
    private var level: Double {
        reading.rms > 0 ? min(1, max(0, (20 * log10(reading.rms) + 60) / 60)) : 0
    }

    private func decibels(_ amplitude: Double) -> String {
        guard hasAudio else { return "—" }
        return amplitude > 0 ? String(format: "%.1f dBFS", 20 * log10(amplitude)) : "−∞ dBFS"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: symbol).font(.headline)
                Spacer()
                Text(hasAudio ? String(format: "%g Hz", reading.rate) : "Awaiting audio")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Canvas { context, size in
                let mid = size.height / 2
                var axis = Path()
                axis.move(to: CGPoint(x: 0, y: mid))
                axis.addLine(to: CGPoint(x: size.width, y: mid))
                context.stroke(axis, with: .color(.secondary.opacity(0.3)), lineWidth: 1)
                guard reading.wave.count > 1 else { return }
                let dx = size.width / CGFloat(reading.wave.count - 1)
                var path = Path()
                for (index, sample) in reading.wave.enumerated() {
                    let y = mid - CGFloat(min(1, max(-1, sample))) * (mid - 1)
                    let point = CGPoint(x: CGFloat(index) * dx, y: y)
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                context.stroke(path, with: .color(color), lineWidth: 1.5)
            }
            .frame(height: 36)
            .accessibilityHidden(true)
            HStack(spacing: 10) {
                // Lightweight vector meter avoids AppKit NSProgressIndicator redraw animations at 8 Hz.
                ZStack(alignment: .leading) {
                    Capsule().fill(.secondary.opacity(0.2))
                    Capsule().fill(color).frame(width: 72 * level)
                }
                .frame(width: 72, height: 6)
                .accessibilityHidden(true)
                Text("RMS " + decibels(reading.rms)).frame(minWidth: 105, alignment: .leading)
                Text("Peak " + decibels(reading.peak)).frame(minWidth: 105, alignment: .leading)
                Spacer(minLength: 0)
                Text("\(reading.clips) clipped")
                Text("\(reading.droppedFrames) dropped")
                    .foregroundStyle(reading.droppedFrames > 0 ? Color.orange : Color.secondary)
                Text("\(reading.discontinuities) gaps")
                    .foregroundStyle(reading.discontinuities > 0 ? Color.orange : Color.secondary)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}
