import Foundation

/// Scaling of waveform peaks for drawing.
public enum WaveformScale {
    /// The level drawn at full height: the loudest peaks except the top 1 %, so a single
    /// click (or a file header read as sound, as the server's peak finder does for WAV files
    /// with extra chunks) doesn't flatten everything else.
    public static func reference(_ peaks: [Double]) -> Double {
        let sorted = peaks.map(abs).sorted()
        guard let top = sorted.last, top > 0 else { return 1 }
        let index = Int((Double(sorted.count - 1) * 0.99).rounded(.down))
        let level = sorted[index]
        return level > 0 ? level : top
    }
}
