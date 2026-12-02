import SwiftUI
import SparkKit

// The playback itself (`TimelinePlayback`) is in SparkKit (Timeline/TimelinePlayback.swift).

/// Mirrored amplitude bars for the visible (trimmed) part of a clip, shaped by the clip's
/// volume and fades so a fade reads as a ramp.
struct WaveformView: View {
    let peaks: [Double]
    let startFraction: Double
    let lengthFraction: Double
    /// Gain 0…1 at a fraction 0…1 of the visible part (volume and fades); nil draws flat.
    var envelope: ((Double) -> Double)?

    var body: some View {
        Canvas { ctx, size in
            guard !peaks.isEmpty else { return }
            let reference = WaveformScale.reference(peaks)
            let from = min(max(0, Int(Double(peaks.count) * startFraction)), peaks.count - 1)
            let count = max(1, Int((Double(peaks.count) * lengthFraction).rounded()))
            let slice = peaks[from..<min(peaks.count, from + count)]
            let bars = max(1, Int(size.width / 2))
            var path = Path()
            for i in 0..<bars {
                let idx = slice.startIndex + i * slice.count / bars
                let level = min(1, slice[min(idx, slice.endIndex - 1)] / reference)
                let gain = envelope?(Double(i) / Double(max(1, bars - 1))) ?? 1
                let h = max(0.5, CGFloat(level * gain) * (size.height / 2 - 4))
                let x = CGFloat(i) * 2
                path.move(to: CGPoint(x: x, y: size.height / 2 - h))
                path.addLine(to: CGPoint(x: x, y: size.height / 2 + h))
            }
            ctx.stroke(path, with: .style(.primary.opacity(0.7)), lineWidth: 1)
        }
    }
}
