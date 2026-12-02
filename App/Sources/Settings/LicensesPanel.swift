import SwiftUI
import SparkKit

/// Hjälp > Licenser: what ships with Flimmer that someone else wrote, and under which licence.
/// Reads the documents in the app bundle (`LicenseLibrary`): the notices file, and, in a build
/// that bundles the local helper, ffmpeg's source and build, the GNU licence texts and
/// Node.js's licence file.
struct LicensesPanel: View {
    static let windowID = "licenses"

    @State private var documents = LicenseLibrary.documents(in: Bundle.main.resourceURL)
    @State private var selection = "notices"
    @State private var text = ""

    private var current: LicenseDocument? { documents.first { $0.id == selection } ?? documents.first }

    var body: some View {
        VStack(spacing: 0) {
            if documents.count > 1 {
                Picker(L("licenses.document"), selection: $selection) {
                    ForEach(documents) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 420)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(L("licenses.document.help"))
                .accessibilityIdentifier("licenses.document")
                Divider()
            }
            if documents.isEmpty {
                ContentUnavailableView(L("licenses.none"), systemImage: "doc.text", description: Text(LicenseLibrary.missing))
            } else {
                LicenseText(text: text, label: current?.title ?? L("licenses.title"))
            }
        }
        .frame(minWidth: 560, minHeight: 420)
        .task(id: current?.id) {
            guard let current else { return }
            // Read off the main actor: Node.js's licence file alone is a few hundred kilobytes.
            text = await Task.detached { LicenseLibrary.text(of: current) }.value
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("licenses.panel")
    }
}

/// Read-only, selectable text with the system's find bar (⌘F). An AppKit text view: the notices
/// are far too long for a SwiftUI `Text`.
private struct LicenseText: NSViewRepresentable {
    let text: String
    let label: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        view.textColor = .labelColor
        view.drawsBackground = false
        NSColor.applySparkLinks(to: view)
        view.textContainerInset = NSSize(width: 14, height: 12)
        view.setAccessibilityIdentifier("licenses.text")
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        view.setAccessibilityLabel(L("licenses.text.spoken", label))
        guard view.string != text else { return }
        view.string = text
        view.scrollToBeginningOfDocument(nil)
    }
}

/// Hjälp > Licenser.
struct LicensesHelpCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(L("licenses.title"), systemImage: "doc.text") { openWindow(id: LicensesPanel.windowID) }
            .help(L("licenses.help"))
    }
}
