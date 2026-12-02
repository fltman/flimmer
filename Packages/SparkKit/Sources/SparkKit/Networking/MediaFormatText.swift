import Foundation

/// The server opens a film, sound or picture file with ffmpeg only when its content is one of
/// the real container formats on its list (videoproducer `server/src/services/ffmpeg-exec.ts`).
/// A file in another format, or one that is a list of other files under a media name, is
/// refused when it is added: `415` with `code: "media_format_refused"` and `format` (ffmpeg's
/// name for what the file is, or `unknown` when ffmpeg cannot read it at all). Nothing of the
/// file is kept. The manual lists what is read ("Vilka format Flimmer läser").
/// A file that was added as a film but is none (`415 film_not_readable`, videoproducer
/// `server/src/services/ffmpeg-exec.ts`): what is wrong with it and what to do, in Swedish.
/// Another answer than `MediaFormatText` (a real film in a format that is not opened).
public enum FilmNotReadableText {
    public static let serverCode = "film_not_readable"

    /// `reason`: the server's `reason` field.
    public static func refused(reason: String?) -> String {
        switch reason {
        case "no_picture":
            L("film.refused.noPicture")
        case "wrong_container":
            L("film.refused.wrongContainer")
        default:
            L("film.refused.unreadable")
        }
    }
}

public enum MediaFormatText {
    public static let serverCode = "media_format_refused"


    /// `format`: the server's `format` field. `isLocal`: the answer is from Flimmer's own helper,
    /// whose ffmpeg reads fewer formats than a server's.
    public static func refused(format: String?, isLocal: Bool) -> String {
        switch format {
        case nil, "unknown":
            return isLocal ? L("mediaFormat.unknown.local") : L("mediaFormat.unknown.server")
        case "concat", "hls", "dash", "sdp", "ffmetadata":
            return isLocal ? L("mediaFormat.list.local") : L("mediaFormat.list.server")
        case let format?:
            return isLocal ? L("mediaFormat.named.local", format) : L("mediaFormat.named.server", format)
        }
    }
}
