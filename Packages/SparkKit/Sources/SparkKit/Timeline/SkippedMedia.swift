import Foundation

/// Media the server left out of an export because they are not the user's own files on it
/// (the server's `lib/own-media.ts`: another workspace's file, a file that is not there, an
/// address outside the server). It counts them, never reads them, and says how many: the
/// `X-Flimmer-Skipped-Media` header on a timeline file, a Final Cut package and a storyboard PDF,
/// and `skippedMedia` in a render's, a batch export's and a project package's answer. The
/// server says how many and not which, so the app says that too, in the export's result;
/// before, it said nothing and the export looked whole.
public enum SkippedMedia {
    public static let header = "X-Flimmer-Skipped-Media"

    /// The count in the header's value: 0 for none, an empty value or anything not a positive whole number.
    public static func count(header value: String?) -> Int {
        guard let value, let n = Int(value.trimmingCharacters(in: .whitespaces)), n > 0 else { return 0 }
        return n
    }

    /// The count in a response's header.
    public static func count(in response: URLResponse?) -> Int {
        count(header: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: header))
    }

    /// Under a timeline file, a Final Cut package, a film, a batch export or a project package:
    /// how many media files are not in it, and why. Nil when none were left out.
    public static func filesNote(_ count: Int) -> String? {
        count > 0 ? L("skippedMedia.files", count: count) : nil
    }

    /// Under a storyboard PDF, where the server counts the shots whose picture it left out
    /// (their frames in the PDF say so). Nil when none were.
    public static func picturesNote(_ count: Int) -> String? {
        count > 0 ? L("skippedMedia.pictures", count: count) : nil
    }
}

/// A timeline file (FCPXML, EDL, CSV, Resolve XML) as the server made it.
public struct TimelineFileExport: Sendable, Equatable {
    public var data: Data
    /// Media files left out of it (`SkippedMedia`).
    public var skippedMedia: Int
    public init(data: Data, skippedMedia: Int = 0) { self.data = data; self.skippedMedia = skippedMedia }
}

/// A storyboard PDF as the server made it.
public struct StoryboardPDFExport: Sendable, Equatable {
    public var data: Data
    /// Shots whose picture was left out (`SkippedMedia.picturesNote`).
    public var skippedPictures: Int
    public init(data: Data, skippedPictures: Int = 0) { self.data = data; self.skippedPictures = skippedPictures }
}
