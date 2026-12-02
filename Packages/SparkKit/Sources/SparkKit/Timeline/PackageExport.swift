import Foundation

/// "Final Cut-paket": `POST /api/export/fcpxml-package`, a zip with the timeline as FCPXML
/// and a `media/` folder with every file it refers to (by relative path), so it opens on
/// another machine. The server streams it; it can be large, so it is downloaded to a file.
public enum PackageExport {
    /// The file name offered in the save panel: "Sjön i dimma – Final Cut-paket.zip". Characters
    /// a file name cannot have are replaced and a leading dot goes (`ExportFileName.safe`); an
    /// empty name becomes "Projekt".
    public static func fileName(project name: String) -> String {
        L("packageExport.fileName", ExportFileName.safe(name, fallback: L("packageExport.fileName.project")))
    }

    /// Where an export is, as shown while it runs.
    public enum State: Sendable, Equatable {
        case idle
        /// `fraction` is nil until the server has said how large the package is.
        case exporting(fraction: Double?, bytes: Int64)
        case finished(URL)
        case failed(String)

        public var isExporting: Bool { if case .exporting = self { true } else { false } }

        /// "Hämtar paketet… 42 % (310 MB)".
        public var status: String? {
            switch self {
            case .idle: nil
            case .exporting(let fraction, let bytes):
                if bytes == 0 { L("packageExport.packing") }
                else if let fraction { L("packageExport.downloading.progress", PackageExport.percent(fraction), PackageExport.megabytes(bytes)) }
                else { L("packageExport.downloading", PackageExport.megabytes(bytes)) }
            case .finished(let url): L("packageExport.saved", url.lastPathComponent)
            case .failed(let message): message
            }
        }
    }

    /// A whole percentage, rounded down: "42 %" / "42%".
    static func percent(_ fraction: Double) -> String {
        ((fraction * 100).rounded(.down) / 100).formatted(.percent.precision(.fractionLength(0)).locale(Localization.locale))
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    public static func megabytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000
        return mb < 10 ? "\(Localization.number(mb, fractionDigits: 1...1)) MB" : "\(Int(mb.rounded())) MB"
    }

    /// What to tell the user when the export fails.
    public static func message(for error: Error) -> String {
        if let api = error as? APIError {
            switch api {
            case .server(let status, let message, _):
                if status == 413 { return L("packageExport.tooLarge") }
                if status == 403 { return L("packageExport.forbidden") }
                if status == 404 { return L("packageExport.notFound") }
                return L("packageExport.serverFailed", String(status), message)
            case .transport(let reason):
                return L("packageExport.unreachable", reason)
            default:
                return L("packageExport.failed", api.localizedDescription)
            }
        }
        if error is CancellationError { return L("packageExport.canceled") }
        return L("packageExport.saveFailed", error.localizedDescription)
    }
}

public extension APIClient {
    /// Downloads the Final Cut package to `destination` (replacing a file there), reporting
    /// progress as (bytes so far, total bytes if the server said). The download goes to a
    /// temporary file first, so a failed or cancelled export leaves nothing half-written.
    ///
    /// `subtitles`: the story's subtitles as SRT (`StorySubtitles`), made here from the
    /// transcripts; the server puts them beside the FCPXML as `<name>.srt` (Final Cut Pro imports
    /// them with File › Import › Captions). Nil: no file.
    ///
    /// Returns how many media files the server left out of the package (`SkippedMedia`).
    @discardableResult
    func exportFinalCutPackage(projectId: String, sceneIds: [String]?, subtitles: String? = nil, to destination: URL,
                               progress: @escaping @Sendable (_ received: Int64, _ total: Int64?) -> Void) async throws -> Int {
        struct Body: Encodable { let projectId: String; let sceneIds: [String]?; let subtitles: String? }
        let body = try APIClient.encoder.encode(Body(projectId: projectId, sceneIds: sceneIds, subtitles: subtitles))
        let (temp, response) = try await downloadRawAnswering("POST", "/api/export/fcpxml-package", body: body, contentType: "application/json",
                                                              progress: progress)
        do {
            try Task.checkCancellation()
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: destination)
            }
            return SkippedMedia.count(in: response)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }
}
