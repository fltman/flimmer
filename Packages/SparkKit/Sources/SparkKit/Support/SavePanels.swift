import Foundation
import UniformTypeIdentifiers

/// A file name the user is offered when saving or exporting: the
/// document's own name, safe on disk. One rule for every panel and for the older helpers
/// (`ScreenplayExport.fileName`, `ProjectPackage.fileName`, `PackageExport.fileName`,
/// `MediaDownload.suggestedFilename`, `APIClient.uniqueFile`), which used to have four.
public enum ExportFileName {
    /// The longest name offered, in characters (the extension comes on top).
    public static let maxLength = 120

    /// A name Finder keeps as it is: "/", ":", "\", line breaks and control characters become "-",
    /// leading dots (a hidden file) and surrounding spaces go, NFC, at most 120 characters. A name
    /// with nothing left but spaces and punctuation becomes `fallback`.
    ///
    /// A project "Akt 1/2" used to be offered as "Akt 1/2.mp4", which the panel saves as
    /// "Akt 1:2.mp4" (Finder shows ":" as "/"); ".utkast" gave a hidden file.
    public static func safe(_ name: String, fallback: String) -> String {
        // Scalar by scalar, so that a mark on a "/" does not hide it; only real control
        // characters (Cc), not the joiners inside an emoji.
        var scalars = String.UnicodeScalarView()
        for scalar in name.precomposedStringWithCanonicalMapping.unicodeScalars {
            let refused = scalar == "/" || scalar == ":" || scalar == "\\"
                || CharacterSet.newlines.contains(scalar) || scalar.properties.generalCategory == .control
            scalars.append(refused ? "-" : scalar)
        }
        let replaced = String(scalars).precomposedStringWithCanonicalMapping
        var base = Substring(replaced.trimmingCharacters(in: .whitespaces))
        while base.first == "." || base.first?.isWhitespace == true { base.removeFirst() }
        var result = String(base.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
        let meaningless = CharacterSet.whitespaces.union(.punctuationCharacters)
        if result.unicodeScalars.allSatisfy({ meaningless.contains($0) }) {
            result = fallback
        }
        return result
    }

    /// `safe(base).ext` (no dot when `ext` is empty).
    public static func file(_ base: String, ext: String, fallback: String) -> String {
        let name = safe(base, fallback: fallback)
        return ext.isEmpty ? name : "\(name).\(ext)"
    }
}

/// Each kind of save or open panel the app shows. Each kind remembers its own folder
/// (`ExportFolders`): the render does not open where the PDF was saved.
public enum SavePanelKind: String, CaseIterable, Sendable {
    // save panels
    case render, timelineFile, storySubtitles, transcript, storyboardPDF, animatic,
         finalCutPackage, projectPackage, media, unreturnedCopy, screenplay, presetFile, chainOfTitle
    // open panels
    case projectImport, presetFolder, agentFolder

    /// An open panel (a file or a folder to read from), not a save panel.
    public var isOpen: Bool {
        switch self {
        case .projectImport, .presetFolder, .agentFolder: true
        default: false
        }
    }

    /// A panel that chooses a folder: what it remembers is the folder itself.
    public var choosesFolder: Bool { self == .presetFolder || self == .agentFolder }

    /// The name when the document's own has nothing left to call it by.
    var fallbackName: String {
        switch self {
        case .screenplay: L("screenplay.fileName.default")
        case .transcript: L("savePanel.fallback.transcript")
        case .animatic: L("savePanel.fallback.animatic")
        case .media: L("mediaDownload.defaultName.image")
        case .unreturnedCopy, .presetFile: L("savePanel.fallback.file")
        default: L("packageExport.fileName.project")
        }
    }
}

/// What one save or open panel shows: the suggested name with its extension, the file type, New
/// Folder, and the texts. The app's one way to ask where (`NSSavePanel.choose`) takes it; the
/// name is never made beside it, so "/" and ":" never reach a panel.
public struct SavePanelSpec: Equatable, Sendable {
    public let kind: SavePanelKind
    /// The suggested file name with its extension; nil for an open panel.
    public var name: String?
    /// Never empty for a save panel.
    public var contentTypes: [UTType]
    /// Ny mapp in every save panel and every folder panel.
    public var canCreateDirectories = true
    public var isExtensionHidden = false
    public var title: String?
    public var message: String?
    public var prompt: String?
    public var nameFieldLabel: String?
    public var choosesFolder = false

    public init(kind: SavePanelKind, name: String?, contentTypes: [UTType]) {
        self.kind = kind
        self.name = name
        self.contentTypes = contentTypes
    }

    /// The panel's identifier ("save.render"), for the system's own memory of the panel.
    public var identifier: String { "save.\(kind.rawValue)" }

    /// The rendered film: the codec's container, or the extension of the file the server made.
    public static func render(project: String, codec: RenderSettings.Codec, serverExtension: String? = nil) -> Self {
        let served = serverExtension?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        let ext = served.isEmpty ? codec.fileExtension : served
        let type: UTType = switch ext {
        case "mp4": .mpeg4Movie
        case "mov": .quickTimeMovie
        default: UTType(filenameExtension: ext) ?? .movie
        }
        return named(.render, project, ext: ext, types: [type])
    }

    /// FCPXML, EDL or Resolve's XML.
    public static func timelineFile(project: String, format: TimelineExportFormat) -> Self {
        let type = UTType(filenameExtension: format.fileExtension) ?? (format == .edl ? .plainText : .xml)
        return named(.timelineFile, project, ext: format.fileExtension, types: [type])
    }

    /// The story's subtitles.
    public static func storySubtitles(project: String, format: TranscriptSubtitles.Format) -> Self {
        named(.storySubtitles, project, ext: format.fileExtension, types: [subtitleType(format)])
    }

    /// One clip's transcript: the clip's name without its extension.
    public static func transcript(clip: String, format: TranscriptSubtitles.Format) -> Self {
        named(.transcript, (clip as NSString).deletingPathExtension, ext: format.fileExtension, types: [subtitleType(format)])
    }

    /// The animatic as a film.
    public static func animatic(name: String) -> Self {
        named(.animatic, name, ext: "mov", types: [.quickTimeMovie])
    }

    /// The Final Cut package (`PackageExport.fileName`).
    public static func finalCutPackage(project: String) -> Self {
        Self(kind: .finalCutPackage, name: PackageExport.fileName(project: project), contentTypes: [.zip])
    }

    /// The project package (`ProjectPackage.fileName`).
    public static func projectPackage(project: String) -> Self {
        let type = UTType(ProjectPackage.typeIdentifier)
            ?? UTType(filenameExtension: ProjectPackage.fileExtension, conformingTo: .zip) ?? .zip
        return Self(kind: .projectPackage, name: ProjectPackage.fileName(project: project), contentTypes: [type])
    }

    /// A canvas picture or film, saved from the lightbox (`MediaDownload.suggestedFilename`).
    public static func media(node: CanvasNode, url: URL) -> Self {
        let name = MediaDownload.suggestedFilename(for: node, url: url)
        let ext = (name as NSString).pathExtension
        let type = UTType(filenameExtension: ext) ?? (node.type == .video ? .movie : .image)
        return Self(kind: .media, name: name, contentTypes: [type])
    }

    /// The script as Fountain, Final Draft or PDF (`ScreenplayExport.fileName`).
    public static func screenplay(title: String, format: ScreenplayExport.Format) -> Self {
        let type: UTType = switch format {
        case .fountain: UTType(filenameExtension: "fountain", conformingTo: .plainText) ?? .plainText
        case .fdx: UTType(filenameExtension: "fdx", conformingTo: .xml) ?? .xml
        case .pdf: .pdf
        }
        return Self(kind: .screenplay, name: ScreenplayExport.fileName(for: title, format: format), contentTypes: [type])
    }

    /// A name the app makes from its own catalog (the storyboard PDF, the chain of title, a
    /// sibling's copy, a preset's file). No types given: the type of the extension.
    public static func file(_ kind: SavePanelKind, base: String, ext: String, types: [UTType]) -> Self {
        let types = types.isEmpty ? [UTType(filenameExtension: ext) ?? .data] : types
        return Self(kind: kind, name: ExportFileName.file(base, ext: ext, fallback: kind.fallbackName), contentTypes: types)
    }

    /// A folder to save into (a preset's files, an agent's folder).
    public static func folder(_ kind: SavePanelKind, prompt: String?, message: String?) -> Self {
        var spec = Self(kind: kind, name: nil, contentTypes: [])
        spec.choosesFolder = true
        spec.prompt = prompt
        spec.message = message
        return spec
    }

    /// A file to open (a project package).
    public static func open(_ kind: SavePanelKind, types: [UTType]) -> Self {
        var spec = Self(kind: kind, name: nil, contentTypes: types)
        spec.canCreateDirectories = false
        return spec
    }

    private static func named(_ kind: SavePanelKind, _ base: String, ext: String, types: [UTType]) -> Self {
        Self(kind: kind, name: ExportFileName.file(base, ext: ext, fallback: kind.fallbackName), contentTypes: types)
    }

    private static func subtitleType(_ format: TranscriptSubtitles.Format) -> UTType {
        UTType(filenameExtension: format.fileExtension) ?? .plainText
    }
}

/// The folder each kind of panel saved in last ("kommer ihåg mappen"), as Glimmer's
/// `export.folder.<kind>`: the render opens where the last film went, the PDF where the last PDF
/// went. The app is not sandboxed, so a path is enough; a folder that is gone (an unplugged disk)
/// is not offered, and the panel opens where the system says.
public struct ExportFolders {
    private let defaults: UserDefaults
    private let fileManager: FileManager

    public init(defaults: UserDefaults = .standard, fileManager: FileManager = .default) {
        self.defaults = defaults
        self.fileManager = fileManager
    }

    static func key(_ kind: SavePanelKind) -> String { "exportFolder.\(kind.rawValue)" }

    /// The folder this kind saved in last; nil when it has saved nothing or the folder is gone.
    public func last(for kind: SavePanelKind) -> URL? {
        guard let stored = defaults.string(forKey: Self.key(kind)), !stored.isEmpty else { return nil }
        var isFolder: ObjCBool = false
        guard fileManager.fileExists(atPath: stored, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        return URL(fileURLWithPath: stored, isDirectory: true)
    }

    /// After OK: the chosen file's folder, or the chosen folder itself for a folder panel.
    public func remember(_ chosen: URL, for kind: SavePanelKind) {
        let folder = kind.choosesFolder ? chosen : chosen.deletingLastPathComponent()
        defaults.set(folder.standardizedFileURL.path, forKey: Self.key(kind))
    }
}
