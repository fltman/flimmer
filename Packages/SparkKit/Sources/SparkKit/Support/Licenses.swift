import Foundation

/// One document the Licenser window can show: a licence text or a notices file that is in the
/// app bundle.
public struct LicenseDocument: Sendable, Equatable, Identifiable {
    public var id: String
    /// Swedish, for the document picker.
    public var title: String
    public var file: URL

    public init(id: String, title: String, file: URL) {
        self.id = id
        self.title = title
        self.file = file
    }
}

/// The licence documents in the app bundle (Hjälp > Licenser).
///
/// `THIRD_PARTY_NOTICES.md` (the repository's file, a bundle resource) is always there: it
/// lists everything that ships and under which licence. The others exist in a build that
/// bundles the local helper (`Tools/release.sh`, or a Debug build staged with
/// `Tools/stage-local-server.sh`), under `Contents/Resources/licenses/`:
/// how ffmpeg was built and from what, the GNU and Mozilla licence texts (the MPL 1.1, cairo's
/// other licence, and the MPL 2.0 of the Rust crates in librsvg and the Skia add-on), the licence files of the
/// native libraries of canvas and Skia in one document, and Node.js's licence file. The licence files of
/// the npm packages stay beside each package (`Contents/Resources/server/node_modules`); the
/// notices file lists them.
public enum LicenseLibrary {
    /// Paths relative to the bundle's `Contents/Resources`, in the order they are listed.
    public static var catalogue: [(id: String, title: String, path: String)] { [
        ("notices", L("licenses.doc.notices"), "THIRD_PARTY_NOTICES.md"),
        ("ffmpeg-build", L("licenses.doc.ffmpegBuild"), "licenses/ffmpeg/BUILD.txt"),
        ("lgpl-2.1", L("licenses.doc.lgpl21"), "licenses/LGPL-2.1.txt"),
        ("lgpl-2.0", "GNU LGPL 2.0 (pango)", "licenses/LGPL-2.0.txt"),
        ("lgpl-3.0", "GNU LGPL 3.0 (libvips)", "licenses/LGPL-3.0.txt"),
        ("gpl-3.0", L("licenses.doc.gpl30"), "licenses/GPL-3.0.txt"),
        ("native", L("licenses.doc.native"), "licenses/NATIVE-LIBRARIES.txt"),
        ("mpl-1.1", L("licenses.doc.mpl11"), "licenses/MPL-1.1.txt"),
        ("mpl-2.0", L("licenses.doc.mpl20"), "licenses/MPL-2.0.txt"),
        ("apache-2.0", "Apache License 2.0", "licenses/Apache-2.0.txt"),
        ("node", L("licenses.doc.node"), "licenses/node/LICENSE"),
    ] }

    /// The documents that exist in `resources`.
    public static func documents(in resources: URL?,
                                 fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [LicenseDocument] {
        guard let resources else { return [] }
        return catalogue.compactMap { entry in
            let file = resources.appendingPathComponent(entry.path)
            return fileExists(file.path) ? LicenseDocument(id: entry.id, title: entry.title, file: file) : nil
        }
    }

    /// The text of a document, or a Swedish line saying it could not be read. Licence files are
    /// UTF-8; a stray byte must not hide the whole text, so invalid bytes are replaced.
    public static func text(of document: LicenseDocument) -> String {
        guard let data = try? Data(contentsOf: document.file) else {
            return L("licenses.unreadable", document.file.lastPathComponent)
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Shown when the bundle has no notices file at all (it always should).
    public static var missing: String { L("licenses.missing") }
}
