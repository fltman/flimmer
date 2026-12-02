import SwiftUI
import AppKit

extension View {
    /// Names the search field that `.searchable(…, prompt:)` adds, for VoiceOver.
    ///
    /// SwiftUI gives that field no accessibility label of its own (only the prompt as a
    /// placeholder), and `.accessibilityLabel` cannot reach it. This finds the window's
    /// `NSSearchField` whose placeholder is `prompt` and names it `label`; it runs again on
    /// every update, since SwiftUI may recreate the field (when the sidebar is hidden and shown).
    func searchFieldAccessibilityLabel(_ label: String, prompt: String) -> some View {
        background(SearchFieldLabeler(label: label, prompt: prompt).frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

private struct SearchFieldLabeler: NSViewRepresentable {
    let label: String
    let prompt: String

    func makeNSView(context: Context) -> Probe { Probe(label: label, prompt: prompt) }

    func updateNSView(_ view: Probe, context: Context) {
        view.label = label
        view.prompt = prompt
        view.scheduleApply()
    }

    final class Probe: NSView {
        var label: String
        var prompt: String

        init(label: String, prompt: String) {
            self.label = label
            self.prompt = prompt
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleApply()
        }

        override func isAccessibilityElement() -> Bool { false }

        /// After the current update, when SwiftUI has put the field in place.
        func scheduleApply() {
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        private func apply() {
            guard let root = window?.contentView?.superview ?? window?.contentView else { return }
            for field in Self.searchFields(in: root)
            where field.placeholderString == prompt || field.placeholderAttributedString?.string == prompt {
                if field.accessibilityLabel() != label { field.setAccessibilityLabel(label) }
            }
        }

        private static func searchFields(in view: NSView) -> [NSSearchField] {
            var found: [NSSearchField] = []
            if let field = view as? NSSearchField { found.append(field) }
            for sub in view.subviews { found += searchFields(in: sub) }
            return found
        }
    }
}
