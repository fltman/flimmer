import SwiftUI
import SparkKit

/// Every keyboard shortcut, grouped (`ShortcutsPanel.tsx` in the web client). Opened from
/// Help > Keyboard Shortcuts.or with ? on the canvas. The canvas, timeline and lightbox keys come
/// from `ShortcutCatalog` (the timeline's and lightbox's handlers use the same `TimelineKeys`
/// and `LightboxKeys`); the project commands from the `WorkflowCommand` catalogue, so what is
/// listed is what the menu bar does.
struct ShortcutsPanel: View {
    static let windowID = "shortcuts"
    @State private var query = ""

    typealias Entry = ShortcutCatalog.Entry
    typealias Section = ShortcutCatalog.Section

    /// The menu bar's commands with a key, from the registry; the canvas's are in its
    /// own sections. The script's elements say that their keys are the text's.
    static var commandSection: Section {
        Section(L("commandGroup.project"), CommandRegistry.all.filter { $0.modes != [.canvas] }.compactMap { spec in
            spec.shortcut.map { key in
                Entry(spec.keyContext == .scriptText ? L("shortcuts.inScriptText", key.label) : key.label, spec.id.title)
            }
        })
    }

    /// The canvas, the timeline and the lightbox (SparkKit, checked against their key
    /// handlers), then the menu commands.
    private var sections: [Section] {
        ShortcutCatalog.filtered(ShortcutCatalog.sections + [Self.commandSection], query: query)
    }

    var body: some View {
        List {
            ForEach(sections) { section in
                SwiftUI.Section(section.title) {
                    ForEach(section.entries) { entry in
                        HStack {
                            Text(entry.title)
                            Spacer(minLength: 12)
                            Text(entry.keys)
                                .font(.body.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: L("shortcuts.search"))
        .overlay {
            if sections.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .frame(minWidth: 420, minHeight: 480)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shortcuts.panel")
    }
}

/// Help > Keyboard Shortcuts.
struct ShortcutsHelpCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // No shortcut: ⌘? belongs to the Help menu's search field.
        Button(L("window.shortcuts"), systemImage: "keyboard") { openWindow(id: ShortcutsPanel.windowID) }
    }
}
