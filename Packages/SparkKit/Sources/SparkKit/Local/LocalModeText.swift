import Foundation

/// Texts for what local mode cannot do.
/// Texts about the user's own keys in local mode.
public enum LocalKeyText {
    /// The helper's refusal of something that needs a Flimmer server (`403`, code `local_mode`).
    public static let needsServerCode = "local_mode"
    public static var needsServer: String { L("localKey.needsServer") }
}

public enum LocalModeText {
    /// The server's error code for a feature that needs ffmpeg (render, lip sync) in local mode.
    public static let needsFfmpegCode = "needs_ffmpeg"

    /// Shown when the helper was started without ffmpeg. A released Flimmer bundles it; this
    /// happens in a development build that was not staged with the media tools.
    public static var needsFfmpeg: String { L("localMode.needsFfmpeg") }
}
