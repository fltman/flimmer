import SwiftUI
import AppKit

/// A push button whose text is its accessibility *title*.
///
/// A SwiftUI `Button("Klar")` on macOS tells assistive technology and scripts its text as the
/// description (`AXDescription`) and has no title, so "the button titled Klar" (System Events,
/// an accessibility tree by title) does not find it. AppKit's own button reports its title as
/// `AXTitle`. This is that button, for the few places where a script or a UI test needs to find
/// a plain text button by its name: the one "Klar" of every tool sheet, and the buttons of the
/// screens around local mode. VoiceOver reads it the same either way.
///
/// It follows `.disabled(_:)` and `.controlSize(_:)` from the environment, and takes its
/// natural size unless `fillsWidth` is set (then it is as wide as it is offered).
struct TitledButton: NSViewRepresentable {
    enum Kind {
        /// An ordinary bordered button.
        case standard
        /// The preferred action, filled with the accent (SwiftUI's `.borderedProminent`).
        case prominent
        /// Text only, in the link colour (SwiftUI's `.link`).
        case link
    }

    enum Key {
        case none
        /// Return.
        case defaultAction
        /// Esc.
        case cancelAction
    }

    let title: String
    var kind: Kind = .standard
    var key: Key = .none
    var destructive = false
    /// The accessibility identifier (`AXIdentifier`).
    var identifier: String?
    /// The accessibility label when it should say more than the title (`AXDescription`).
    var label: String?
    var fillsWidth = false
    /// The button closes its sheet: the action runs a turn later, so that an AX press is answered
    /// before the sheet and the button go (else AXPress gets kAXErrorCannotComplete, −25200,
    /// though the sheet closes). Return and Esc work as before.
    var dismisses = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    init(_ title: String, kind: Kind = .standard, key: Key = .none, destructive: Bool = false,
         identifier: String? = nil, dismisses: Bool = false, label: String? = nil, fillsWidth: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.kind = kind
        self.key = key
        self.destructive = destructive
        self.identifier = identifier
        self.label = label
        self.fillsWidth = fillsWidth
        self.dismisses = dismisses
        self.action = action
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.fire))
        button.setButtonType(.momentaryPushIn)
        button.setContentHuggingPriority(.defaultHigh, for: .vertical)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        context.coordinator.dismisses = dismisses
        button.title = title
        button.isEnabled = isEnabled
        button.controlSize = switch controlSize {
        case .mini: .mini
        case .small: .small
        case .large: .large
        case .extraLarge: .extraLarge
        default: .regular
        }
        button.font = .systemFont(ofSize: NSFont.systemFontSize(for: button.controlSize))
        button.hasDestructiveAction = destructive
        switch kind {
        case .standard:
            button.bezelStyle = .push
            button.isBordered = true
            button.tintProminence = .automatic
            button.contentTintColor = nil
        case .prominent:
            button.bezelStyle = .push
            button.isBordered = true
            button.tintProminence = .primary
            button.contentTintColor = nil
        case .link:
            button.isBordered = false
            button.contentTintColor = .sparkAccent   // Flimmer's orange, never the system's blue link colour
        }
        button.keyEquivalent = switch key {
        case .none: ""
        case .defaultAction: "\r"
        case .cancelAction: "\u{1b}"
        }
        button.setAccessibilityIdentifier(identifier)
        // The title is the button's name; a label only when it says more.
        button.setAccessibilityLabel(label)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView button: NSButton, context: Context) -> CGSize? {
        let natural = button.fittingSize
        guard fillsWidth, let width = proposal.width, width.isFinite, width > natural.width else { return natural }
        return CGSize(width: width, height: natural.height)
    }

    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        var dismisses = false
        init(action: @escaping () -> Void) { self.action = action }
        @objc func fire() {
            guard dismisses else { action(); return }
            let action = action
            DispatchQueue.main.async { action() }
        }
    }
}
