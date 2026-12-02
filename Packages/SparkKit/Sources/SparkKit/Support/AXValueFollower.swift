import AppKit
import SwiftUI

// A TEXT FIELD'S BINDING FOLLOWS A VALUE SET THROUGH ACCESSIBILITY.
//
// Voice Control, dictation and other assistive apps (and a pass's own AX tool) write a text
// field's text by setting its AXValue. A SwiftUI `TextField` on macOS is an NSTextField inside,
// and its binding is told of a change only by the field editor's notifications while the user
// types. A value set through AX while the field is not being edited changes the text the field
// shows and nothing else: the prompt bar showed the words and its send button stayed off (test
// round D, part 4, P4b). `.followsAccessibilityValue($text)` puts a view without size or
// accessibility beside the field that finds the field (the editable NSTextField under the same
// frame) and, while it is not being edited, takes a text the FIELD changed by itself into the
// binding: at once when the field's `stringValue` is set (key-value observing), and else within
// half a second (a check while the window is on screen). `TextFieldFollow` decides, on strings
// alone, and never fights the binding: a text the app put into the binding is not undone, and
// nothing is taken while the user types or an input method composes.

/// The decision: what the binding must take from the field, or nothing.
public struct TextFieldFollow: Equatable, Sendable {
    /// What the field showed at the last look.
    public private(set) var lastSeen: String

    public init(_ shown: String = "") { lastSeen = shown }

    /// The field shows `shown`, the binding holds `bound`. Only a change of the field's own (it
    /// shows something other than at the last look, and other than the binding) is taken; a new
    /// text in the binding that the field does not show yet is the app's, and is left alone.
    public mutating func adopt(shown: String, bound: String) -> String? {
        defer { lastSeen = shown }
        guard shown != lastSeen, shown != bound else { return nil }
        return shown
    }
}

public extension View {
    /// The binding follows a text that an assistive app sets as the field's AXValue (see above).
    /// For a `TextField` bound to `text`; put it on the field itself.
    func followsAccessibilityValue(_ text: Binding<String>) -> some View {
        background(AXValueFollower(text: text))
    }
}

/// The view beside the field. Public for its tests.
public struct AXValueFollower: NSViewRepresentable {
    @Binding public var text: String

    public init(text: Binding<String>) { _text = text }

    public func makeNSView(context: Context) -> AXValueFollowerView {
        let view = AXValueFollowerView()
        view.read = { text }
        view.write = { text = $0 }
        return view
    }

    public func updateNSView(_ view: AXValueFollowerView, context: Context) {
        view.read = { text }
        view.write = { text = $0 }
    }
}

public final class AXValueFollowerView: NSView {
    var read: () -> String = { "" }
    var write: (String) -> Void = { _ in }
    private var follow = TextFieldFollow()
    private weak var field: NSTextField?
    private var observation: NSKeyValueObservation?
    private var timer: Timer?
    /// How often the field is looked at while the window is on screen.
    public static let interval: TimeInterval = 0.5

    public override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    // Never in the way: no clicks, no accessibility element of its own.
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
    public override func isAccessibilityElement() -> Bool { false }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate(); timer = nil
        observation = nil; field = nil
        guard window != nil else { return }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Found as soon as the field is laid out, so that a text set right away is seen as a change.
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { _ = self?.check() } }
    }

    /// One look: finds the field when it is not known yet, and takes its own change, if any.
    /// Returns what the binding was given (for the tests).
    @discardableResult
    public func check() -> String? {
        guard let field = field ?? attach() else { return nil }
        // While the field is edited its editor tells the binding itself (and an input method may
        // be composing): nothing is taken then, and what it shows is seen again afterwards.
        if field.currentEditor() != nil {
            _ = follow.adopt(shown: read(), bound: read())
            return nil
        }
        guard let taken = follow.adopt(shown: field.stringValue, bound: read()) else { return nil }
        write(taken)
        return taken
    }

    private func attach() -> NSTextField? {
        guard let found = Self.field(under: self) else { return nil }
        field = found
        follow = TextFieldFollow(found.stringValue)
        observation = found.observe(\.stringValue, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = self?.check() } }
        }
        return found
    }

    /// The editable text field under the same frame as `view`: of the nearest ancestor that holds
    /// any, the one that covers most of `view` (not one inside `view`).
    public static func field(under view: NSView) -> NSTextField? {
        let frame = view.convert(view.bounds, to: nil)
        var ancestor = view.superview
        while let current = ancestor {
            var best: NSTextField?
            var bestArea: CGFloat = 0
            for field in textFields(in: current) where field.isEditable && !field.isDescendant(of: view) {
                let overlap = field.convert(field.bounds, to: nil).intersection(frame)
                guard !overlap.isNull else { continue }
                let area = overlap.width * overlap.height
                if area > bestArea { best = field; bestArea = area }
            }
            if let best { return best }
            ancestor = current.superview
        }
        return nil
    }

    private static func textFields(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { sub -> [NSTextField] in
            (sub as? NSTextField).map { [$0] + textFields(in: sub) } ?? textFields(in: sub)
        }
    }
}
