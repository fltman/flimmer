import Foundation

/// A whole project that someone put in the arbetsyta's trash, or restored from it
/// (`project:trashed` / `project:restored` on the event socket).
public struct ProjectTrashChange: Sendable, Equatable {
    public var projectId: String
    /// False: it went to the trash. True: it came back.
    public var restored: Bool
    public var name: String
    public var byUserId: String
    /// The name of who did it; empty when the server did not say.
    public var byName: String

    public init(projectId: String, restored: Bool = false, name: String = "", byUserId: String = "", byName: String = "") {
        self.projectId = projectId
        self.restored = restored
        self.name = name
        self.byUserId = byUserId
        self.byName = byName
    }
}

/// What an open project had that the server never got, counted at the moment the project was
/// closed under the user (it went to the trash). Said in the notice, so that nothing is lost
/// without a word.
public struct UnsavedWork: Sendable, Equatable {
    /// Canvas objects added or changed, and removed, that were not saved yet.
    public var canvasChanged: Int
    public var canvasRemoved: Int
    /// Files that were still being uploaded.
    public var uploads: Int
    /// Anything else, already in words ("Shot 3: ändringar i inspektören").
    public var other: [String]
    /// The canvas changes are kept in the project's journal on this Mac: the notice
    /// says where they are, and the project list offers them as a new project or a file.
    public var canvasKeptOnThisMac: Bool
    /// The name of a screenplay with text that was not sent (block 403→404).
    public var screenplay: String?
    /// That text is in the script journal on this Mac: the line says so.
    public var screenplayKeptOnThisMac: Bool

    public init(canvasChanged: Int = 0, canvasRemoved: Int = 0, uploads: Int = 0, other: [String] = [], canvasKeptOnThisMac: Bool = false,
                screenplay: String? = nil, screenplayKeptOnThisMac: Bool = false) {
        self.screenplayKeptOnThisMac = screenplayKeptOnThisMac
        self.canvasChanged = canvasChanged
        self.canvasRemoved = canvasRemoved
        self.uploads = uploads
        self.other = other
        self.canvasKeptOnThisMac = canvasKeptOnThisMac
        self.screenplay = screenplay
    }

    public static let none = UnsavedWork()
    public var isEmpty: Bool { canvasChanged == 0 && canvasRemoved == 0 && uploads == 0 && other.isEmpty && screenplay == nil }

    /// One line per kind of thing that did not reach the server.
    public var lines: [String] {
        var lines: [String] = []
        if canvasChanged > 0 {
            lines.append(L("unsaved.canvasChanged", count: canvasChanged))
        }
        if canvasRemoved > 0 {
            lines.append(L("unsaved.canvasRemoved", count: canvasRemoved))
        }
        if canvasKeptOnThisMac, canvasChanged > 0 || canvasRemoved > 0 {
            lines.append(L("unsaved.canvasKept"))
        }
        if uploads > 0 { lines.append(L("unsaved.uploads", count: uploads)) }
        if let screenplay { lines.append(screenplayKeptOnThisMac ? L("unsaved.screenplayKept", screenplay) : L("unsaved.screenplay", screenplay)) }
        return lines + other
    }
}

/// The notice for a project that was closed under the user while it was open: it went to the
/// trash, the user was taken out of it, or the server no longer hands it out (block 403→404). What
/// happened, who did it, what did not get saved, where it is now, and the ways to keep the unsaved.
public struct ProjectTrashedNotice: Sendable, Equatable, Identifiable {
    /// Why the project was closed, as far as it is known.
    public enum Why: Sendable, Equatable {
        case trashed
        /// The user was taken out of the project (`project:access-removed`, or the channel's `removed`).
        case removed
        /// The server answers "not found" for the project and does not say why.
        case unknown

        public init(_ reason: ProjectAccess.Reason) {
            switch reason {
            case .trashed: self = .trashed
            case .removed: self = .removed
            case .unknown: self = .unknown
            }
        }
    }

    public var projectId: String
    public var projectName: String
    /// Who did it; empty when it is not known (the server closed the project's connection or
    /// answered "not found" before any event said who).
    public var byName: String
    /// The signed-in user did it themselves.
    public var byMe: Bool
    public var why: Why
    public var unsaved: UnsavedWork
    /// The canvas as this Mac had it at the close, for Exportera ändringarna… (nil: nothing to export).
    public var rescue: CanvasJournalOrphan?
    /// Screenplay text that was not sent, for Exportera manuset….
    public var screenplay: UnsentScreenplay?

    public var id: String { projectId }

    /// False when all that is known is that the server no longer has the project for this
    /// user: it is in the trash, or the user was removed from it (kept beside `why`).
    public var knownTrashed: Bool {
        get { why == .trashed }
        set { why = newValue ? .trashed : (why == .trashed ? .unknown : why) }
    }

    public init(projectId: String, projectName: String, byName: String = "", byMe: Bool = false, knownTrashed: Bool = true, unsaved: UnsavedWork = .none) {
        self.init(projectId: projectId, projectName: projectName, byName: byName, byMe: byMe, why: knownTrashed ? .trashed : .unknown, unsaved: unsaved)
    }

    public init(projectId: String, projectName: String, byName: String = "", byMe: Bool = false, why: Why, unsaved: UnsavedWork = .none) {
        self.projectId = projectId
        self.projectName = projectName
        self.byName = byName
        self.byMe = byMe
        self.why = why
        self.unsaved = unsaved
    }

    /// A later signal said more (block 403→404, `ProjectAccess.onRefined`): the words change, the
    /// count does not.
    public mutating func refine(_ reason: ProjectAccess.Reason) {
        why = Why(reason)
        switch reason {
        case .removed(let name), .trashed(let name): if !name.isEmpty { byName = name }
        case .unknown: break
        }
    }

    /// The sheet's symbol: a person taken out, or the trash.
    public var symbol: String { why == .removed ? "person.crop.circle.badge.xmark" : "trash" }
    /// Exportera ändringarna…: canvas changes the server did not take.
    public var offersExportChanges: Bool { rescue != nil && unsaved.canvasChanged + unsaved.canvasRemoved > 0 }
    /// Exportera manuset…: screenplay text that was not sent.
    public var offersExportScreenplay: Bool { screenplay != nil }
    public static var exportChangesTitle: String { ProjectCloseGuard.exportTitle }
    public static var exportChangesHelp: String { L("projectClosed.exportChanges.help") }
    public static var exportScreenplayTitle: String { L("projectClosed.exportScreenplay") }
    public static var exportScreenplayHelp: String { L("projectClosed.exportScreenplay.help") }
    public static func exported(_ fileName: String) -> String { L("projectClosed.exported", fileName) }

    public init(_ change: ProjectTrashChange, fallbackName: String, myUserId: String?, unsaved: UnsavedWork) {
        let name = change.name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(projectId: change.projectId, projectName: name.isEmpty ? fallbackName : name,
                  byName: change.byName.trimmingCharacters(in: .whitespacesAndNewlines),
                  byMe: !change.byUserId.isEmpty && change.byUserId == myUserId, unsaved: unsaved)
    }

    public static var title: String { L("projectClosed.title") }

    /// The sheet offers Återställ when the user put the project in the trash themselves and it
    /// is known to be there (someone else's decision is taken back from the trash, not here).
    public var offersRestore: Bool { byMe && knownTrashed }

    /// "Projektet ”Filmen” lades i papperskorgen av Anna." / "Du har inte längre tillgång till
    /// projektet ”Filmen”. Anna tog bort dig ur det."
    public var headline: String {
        switch why {
        case .unknown: return L("projectClosed.gone", projectName)
        case .removed: return byName.isEmpty ? L("projectClosed.removed", projectName) : L("projectClosed.removedBy", projectName, byName)
        case .trashed: break
        }
        if byMe { return L("projectClosed.byMe", projectName) }
        return byName.isEmpty ? L("projectClosed.bySomeone", projectName) : L("projectClosed.byOther", projectName, byName)
    }

    /// Where it is, and how it comes back. Nothing empties the trash automatically.
    public var whereItIs: String {
        switch why {
        case .trashed: L("projectClosed.where.trashed")
        case .removed: L("projectClosed.where.removed")
        case .unknown: L("projectClosed.where.gone")
        }
    }

    /// Nil when everything had been saved; else the heading for `unsaved.lines`.
    public var unsavedHeading: String? {
        unsaved.isEmpty ? nil : L("projectClosed.unsavedHeading")
    }

    /// Said when everything had been saved.
    public static var allSaved: String { L("projectClosed.allSaved") }

    /// The whole notice as one text (VoiceOver, the agent API's status).
    public var spoken: String {
        ([headline] + (unsavedHeading.map { [$0] + unsaved.lines } ?? [Self.allSaved]) + [whereItIs]).joined(separator: " ")
    }
}
