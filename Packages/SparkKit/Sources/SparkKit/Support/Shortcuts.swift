import Foundation

// MARK: - The keys the timeline and the lightbox handle

/// Modifier keys of a key press, without AppKit (the app maps `NSEvent.ModifierFlags`).
public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let shift = KeyModifiers(rawValue: 1)
    public static let command = KeyModifiers(rawValue: 2)
    public static let option = KeyModifiers(rawValue: 4)
    public static let control = KeyModifiers(rawValue: 8)
}

/// What a key does on the timeline. The timeline window's key monitor asks `TimelineKeys`,
/// and the Kortkommandon window lists the same actions (`ShortcutCatalog`), so the two can't
/// drift apart (`ShortcutCatalogTests`).
public enum TimelineKeyAction: String, CaseIterable, Sendable {
    case frameBack, frameForward, secondBack, secondForward, toStart, toEnd
    /// ⌫: delete the selected audio clips.
    case deleteSelection
    /// Esc: clear the clip selection.
    case clearSelection
    /// ⌥↑ / ⌥↓: the previous or next take of the selected clip's take group becomes active.
    case previousTake, nextTake
    /// ⌥T: collapse or expand the selected clip's take group.
    case toggleTakes
}

public enum TimelineKeys {
    /// Mac virtual key codes.
    public enum Code {
        public static let leftArrow: UInt16 = 123
        public static let rightArrow: UInt16 = 124
        public static let home: UInt16 = 115
        public static let end: UInt16 = 119
        public static let delete: UInt16 = 51
        public static let forwardDelete: UInt16 = 117
        public static let escape: UInt16 = 53
        public static let upArrow: UInt16 = 126
        public static let downArrow: UInt16 = 125
        public static let t: UInt16 = 17
    }

    /// Every key press the timeline's monitor handles.
    public static let bindings: [(code: UInt16, modifiers: KeyModifiers, action: TimelineKeyAction)] = [
        (Code.leftArrow, [], .frameBack), (Code.rightArrow, [], .frameForward),
        (Code.leftArrow, [.shift], .secondBack), (Code.rightArrow, [.shift], .secondForward),
        (Code.home, [], .toStart), (Code.end, [], .toEnd),
        (Code.delete, [], .deleteSelection), (Code.forwardDelete, [], .deleteSelection),
        (Code.escape, [], .clearSelection),
        // Only while the timeline has the keys: in a text field ⌥↑ ⌥↓ ⌥T keep their own meaning.
        (Code.upArrow, [.option], .previousTake), (Code.downArrow, [.option], .nextTake),
        (Code.t, [.option], .toggleTakes),
    ]

    /// The action for a key press, nil for keys the timeline leaves alone.
    public static func action(code: UInt16, modifiers: KeyModifiers) -> TimelineKeyAction? {
        bindings.first { $0.code == code && $0.modifiers == modifiers }?.action
    }

    /// The transport's buttons: play/pause on Space, split at the playhead on ⌘B.
    public static let playPause: (key: Character, modifiers: KeyModifiers) = (" ", [])
    public static let split: (key: Character, modifiers: KeyModifiers) = ("b", [.command])
    /// Held while clicking a clip: add it to the selection or take it out.
    public static let extendSelection: KeyModifiers = [.command, .shift]
    /// Held while dragging: no snapping.
    // action: timeline.underDragStangerAvFastningen
    public static let freeDrag: KeyModifiers = .command
    /// Held while scrolling over the tracks: zoom.
    public static let scrollZoom: KeyModifiers = .command
}

/// What a key does in the lightbox (canvas images and videos, full screen).
public enum LightboxKeyAction: String, CaseIterable, Sendable {
    case previous, next, close, zoomIn, zoomOut, resetZoom, toggleInfo
}

public enum LightboxKeys {
    public enum Key: Hashable, Sendable {
        case leftArrow, rightArrow, escape
        case character(Character)
    }

    /// The characters the lightbox takes (`onKeyPress(characters:)`).
    public static let characters = "+=-0iI"

    public static func action(for key: Key) -> LightboxKeyAction? {
        switch key {
        case .leftArrow: .previous
        case .rightArrow: .next
        case .escape: .close
        case .character(let c):
            switch c {
            case "+", "=": .zoomIn
            case "-": .zoomOut
            case "0": .resetZoom
            case "i", "I": .toggleInfo
            default: nil
            }
        }
    }
}

// MARK: - Return on the canvas

/// What Return does on the canvas, decided from the selection alone (so that it has a test):
/// with exactly one node selected it edits a note's or a frame's text, or opens a picture or
/// a film in the lightbox; otherwise the key is not the canvas's.
///
/// The selection is set in the same event as the click (`mouseDown`), before anything is
/// drawn or animated, so Return right after a click finds it: there is no moment in between
/// where the node is clicked but not selected.
public enum CanvasReturnKey {
    public enum Action: Equatable, Sendable {
        case edit(String)
        case open(String)
        /// One node is selected and Return does nothing with it (a locked note, a sound, a
        /// read-only project's note): the key is taken, nothing happens.
        case nothing
    }

    /// nil: not the canvas's key (nothing or several nodes selected).
    public static func action(selection: Set<String>, node: (String) -> CanvasNode?, canEdit: Bool) -> Action? {
        guard selection.count == 1, let id = selection.first else { return nil }
        guard let node = node(id) else { return .nothing }
        switch node.type {
        case .stickyNote, .textLabel, .group, .wormhole:
            return canEdit && !node.locked ? .edit(id) : .nothing
        case .image, .video:
            return .open(id)
        default:
            return .nothing
        }
    }
}

/// "Space is held: the pointer pans." The canvas hears the key go down and come up; when the
/// key comes up somewhere else (the window lost the keyboard, another view took it, the app
/// was left with the key down) the canvas never hears it, and every later click panned the
/// board instead of selecting. So the latch is also dropped whenever the canvas stops being
/// the one that gets the keys.
public struct SpacePanLatch: Equatable, Sendable {
    public private(set) var isHeld = false
    public init() {}
    public mutating func keyDown() { isHeld = true }
    public mutating func keyUp() { isHeld = false }
    /// The canvas is no longer first responder, or its window is no longer the key window.
    public mutating func lostKeyboard() { isHeld = false }
}

// MARK: - The Keyboard Shortcuts window

/// Every shortcut the Kortkommandon window lists, grouped (`ShortcutsPanel.tsx` in the web
/// client). The menu commands are added by the app from its command catalogue.
public enum ShortcutCatalog {
    public struct Entry: Identifiable, Hashable, Sendable {
        /// The keys as the window shows them.
        public var keys: String
        public var title: String
        /// The keys as the manual's table writes them (chapter 16), when it has the row.
        public var manual: String?
        /// The handler actions the entry stands for (checked against the handlers).
        public var timeline: [TimelineKeyAction]
        public var lightbox: [LightboxKeyAction]
        public var id: String { keys + title }

        public init(_ keys: String, _ title: String, manual: String? = nil,
                    timeline: [TimelineKeyAction] = [], lightbox: [LightboxKeyAction] = []) {
            self.keys = keys
            self.title = title
            self.manual = manual
            self.timeline = timeline
            self.lightbox = lightbox
        }
    }

    public struct Section: Identifiable, Hashable, Sendable {
        public var title: String
        /// The manual's heading for the same keys (chapter 16), if it has one.
        public var manualHeading: String?
        public var entries: [Entry]
        public var id: String { title }
        public init(_ title: String, manualHeading: String? = nil, _ entries: [Entry]) {
            self.title = title
            self.manualHeading = manualHeading
            self.entries = entries
        }
    }

    /// The canvas: the board's own keys and the Ordna and Visa commands, read from the registry,
    /// so the window lists the keys the menu bar has.
    public static var canvas: [Section] {
        func keys(_ id: CommandID) -> String { [id.spec.viewKey, id.spec.shortcut?.label].compactMap { $0 }.joined(separator: " / ") }
        func entry(_ id: CommandID, _ title: String) -> Entry { Entry(keys(id), title) }
        func label(_ id: CommandID) -> String { id.spec.shortcut?.label ?? "" }
        return [
            Section(L("shortcuts.section.canvasTools"), manualHeading: "Canvas: tools", [
                entry(.toolSelect, L("shortcuts.select")),
                entry(.toolPan, L("shortcuts.pan")),
                entry(.toolPen, L("shortcuts.pen")),
                entry(.toolArrow, L("shortcuts.arrow")),
                entry(.toolRectangle, L("shortcuts.rectangle")),
                entry(.toolEllipse, L("shortcuts.ellipse")),
                entry(.toolLine, L("shortcuts.line")),
                Entry("N", L("shortcuts.newNote")),
                entry(.newText, L("shortcuts.newText")),
                Entry(CommandID.newPortal.spec.viewKey ?? "", L("shortcuts.newPortal")),
                Entry("esc", L("shortcuts.deselect")),
            ]),
            Section(L("shortcuts.section.edit"), manualHeading: "Canvas: editing", [
                Entry("⌘Z / ⇧⌘Z", L("shortcuts.undoRedo")),
                Entry("⌘A", L("shortcuts.selectAll")),
                entry(.duplicate, L("shortcuts.duplicate")),
                Entry("⌫", L("shortcuts.delete")),
                Entry("⏎", L("shortcuts.return")),
                entry(.group, L("shortcuts.group")),
                entry(.ungroup, L("shortcuts.ungroup")),
                entry(.lock, L("shortcuts.lock")),
                entry(.shotsFromSelection, L("shortcuts.shotsFromSelection")),
            ]),
            Section(L("shortcuts.section.arrange"), manualHeading: "Canvas: arranging", [
                entry(.bringForward, L("shortcuts.forward")),
                entry(.sendBackward, L("shortcuts.backward")),
                entry(.bringToFront, L("shortcuts.front")),
                entry(.sendToBack, L("shortcuts.back")),
            ]),
            Section(L("shortcuts.section.view"), manualHeading: "Canvas: view", [
                Entry("\(label(.zoomIn)) / \(label(.zoomOut))", L("shortcuts.zoom")),
                Entry("\(label(.zoomToFit)) / F", L("shortcuts.fit")),
                entry(.actualSize, L("shortcuts.actualSize")),
                entry(.showGrid, L("shortcuts.grid")),
                entry(.showMinimap, L("shortcuts.minimap")),
                entry(.backToParent, L("shortcuts.parent")),
                entry(.writePrompt, L("shortcuts.writePrompt")),
                Entry("?", L("shortcuts.shortcuts")),
            ]),
        ]
    }

    /// The timeline: the keys of its key monitor and transport, and the mouse with modifiers.
    public static var timeline: Section { Section(L("shortcuts.section.timeline"), manualHeading: "Timeline", [
        Entry(L("shortcuts.key.space"), L("shortcuts.playPause"), manual: "Space"),
        Entry("← / →", L("shortcuts.frameStep"), manual: "← / →", timeline: [.frameBack, .frameForward]),
        Entry("⇧← / ⇧→", L("shortcuts.secondStep"), manual: "⇧← / ⇧→", timeline: [.secondBack, .secondForward]),
        Entry("Home / End", L("shortcuts.startEnd"), manual: "Home / End", timeline: [.toStart, .toEnd]),
        Entry("⌘B", L("shortcuts.split"), manual: "⌘B"),
        Entry("⌫", L("shortcuts.deleteClips"), manual: "⌫", timeline: [.deleteSelection]),
        Entry(L("shortcuts.key.click"), L("shortcuts.extend"), manual: "⌘-click or ⇧-click a clip"),
        Entry("esc", L("shortcuts.deselectClips"), manual: "⎋", timeline: [.clearSelection]),
        Entry("⌥↑ / ⌥↓", L("shortcuts.takePrevNext"), manual: "⌥↑ / ⌥↓", timeline: [.previousTake, .nextTake]),
        Entry("⌥T", L("shortcuts.takeCollapse"), manual: "⌥T", timeline: [.toggleTakes]),
        Entry(L("shortcuts.key.drag"), L("shortcuts.freeDrag"), manual: "⌘ while dragging"),
        Entry(L("shortcuts.key.scroll"), L("shortcuts.zoomTimeline"), manual: "⌘-scroll"),
        Entry(L("shortcuts.key.slip"), L("shortcuts.slip"), manual: "⌥-drag on a shot"),
        Entry("⌘Z / ⇧⌘Z", L("shortcuts.undoLast"), manual: "⌘Z / ⇧⌘Z"),
    ]) }

    /// The lightbox: its keys, and zooming and panning a picture.
    public static var lightbox: Section { Section(L("shortcuts.section.lightbox"), manualHeading: "Lightbox", [
        Entry("← / →", L("shortcuts.prevNext"), manual: "← / →", lightbox: [.previous, .next]),
        Entry(L("shortcuts.key.zoom"), L("shortcuts.zoom"), manual: "+ or = / −", lightbox: [.zoomIn, .zoomOut]),
        Entry("0", L("shortcuts.resetZoom"), manual: "0", lightbox: [.resetZoom]),
        Entry("I", L("shortcuts.info"), manual: "I", lightbox: [.toggleInfo]),
        Entry("esc", L("shortcuts.close"), manual: "⎋", lightbox: [.close]),
        Entry(L("shortcuts.key.zoomPointer"), L("shortcuts.zoomPointer"), manual: "⌘-scroll, a mouse wheel or pinch"),
        Entry(L("shortcuts.key.doubleClick"), L("shortcuts.zoomPoint"), manual: "Double-click or two-finger double-tap"),
        Entry(L("shortcuts.key.panPicture"), L("shortcuts.panPicture"), manual: "Drag, or scroll with two fingers"),
        Entry(L("shortcuts.key.model"), L("shortcuts.model"), manual: "Drag or scroll on a 3D model"),
    ]) }

    /// Everything but the menu commands, in the window's order.
    public static var sections: [Section] { canvas + [timeline, lightbox] }

    /// The sections with entries whose title or keys contain `query` (all for an empty query).
    public static func filtered(_ sections: [Section], query: String) -> [Section] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return sections }
        return sections.compactMap { section in
            let hits = section.entries.filter { $0.title.lowercased().contains(q) || $0.keys.lowercased().contains(q) }
            return hits.isEmpty ? nil : Section(section.title, manualHeading: section.manualHeading, hits)
        }
    }
}
