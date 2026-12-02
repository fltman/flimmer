import Foundation

public extension AudioTrack {
    /// The fades as they are heard: when the two together are longer than the clip's audible
    /// part (a short or trimmed clip) both shrink in proportion, so the fade-in ends where the
    /// fade-out begins. The stored values are kept, so a clip
    /// that is made longer again gets its full fades back. The server's render does the same.
    var effectiveFades: (fadeIn: Double, fadeOut: Double) {
        Self.fitFades(fadeIn: fadeIn ?? 0, fadeOut: fadeOut ?? 0, length: playLength)
    }

    static func fitFades(fadeIn: Double, fadeOut: Double, length: Double) -> (fadeIn: Double, fadeOut: Double) {
        guard length > 0 else { return (0, 0) }
        var fadeIn = max(0, fadeIn)
        var fadeOut = max(0, fadeOut)
        let sum = fadeIn + fadeOut
        if sum > length {
            fadeIn = fadeIn * length / sum
            fadeOut = length - fadeIn
        }
        return (fadeIn, fadeOut)
    }

    /// Longest fade the editor offers for this clip.
    var maximumFade: Double { max(0.1, (playLength * 10).rounded(.down) / 10) }
}
