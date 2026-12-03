import AppKit
import SwiftUI

// A TEXT FIELD'S BINDING FOLLOWS A VALUE SET THROUGH ACCESSIBILITY.
//
// Voice Control, dictation and other assistive apps (and a pass's own AX tool) write a text
// field's text by setting its AXValue. A SwiftUI `TextField` on macOS is an NSTextField inside
// (`SwiftUI.AppKitTextField`, cell `_SystemTextFieldCell`), and the element an assistive app
// talks to is its CELL: the cell is the accessibility element (role AXTextField, AXValue
// settable), the control is not. Setting AXValue makes AppKit call the cell's
// `accessibilitySetValue(_:forAttribute: .value)` / `setAccessibilityValue(_:)`, which sets the
// cell's string (the cell's `stringValue` and `objectValue` change under key-value observing;
// the control's own `stringValue` setter is never called). No field editor is involved, so no
// `NSText` change, no `NSControl.textDidChangeNotification`, and the field's delegate
// (`SwiftUI.PlatformTextFieldCoordinator`) never gets `controlTextDidChange(_:)`, the one place
// where it writes the binding while text changes (its other two, end of editing and the
// action, come only around editing too). The field shows the new text and the binding keeps
// the old one: the prompt bar's send button stayed off in a scripted GUI check, the
// library's Edit sheet saved no "Name in the Screenplay", and Search Assets' Tag stayed off.
// Typing works because keys go through the field editor; an AX value set while the field IS
// being edited goes to the field editor too, and works.
//
// `.followsAccessibilityValue($text)` puts a view without size or accessibility beside the
// field that finds the field (the editable NSTextField under the same frame) and, while it is
// not being edited, hands a text the FIELD changed by itself on the way typing does: it tells
// the field's delegate `controlTextDidChange(_:)`, as the field editor would have, and writes
// the binding itself only if the delegate did not. It looks at once when the cell's
// `stringValue` changes (an AX set) or the control's does (key-value observing; the cell's
// without asking for values, see `attach()`), and else within half a second (a check while
// the window is on screen). `TextFieldFollow` decides, on
// strings alone, and never fights the binding: a text the app put into the binding is not
// undone, and nothing is taken while the user types or an input method composes.
// Every SwiftUI `TextField` bound to a string in the app has it (`FormTextField` and
// `FormTextArea` carry it for theirs; `AXValueFollowerTests` holds the app to it).
//
// A `SecureField` has the same fault and the same cure: it is an
// `NSSecureTextField` (`SwiftUI.AppKitSecureTextField`, cell `NSSecureTextFieldCell`, the same
// `PlatformTextFieldCoordinator` as its delegate), its cell is the element (role AXTextField,
// subrole AXSecureTextField, AXValue settable), an AX set changes the cell's string and nothing
// tells the binding. What differs: its field editor is an `NSSecureTextView`, and its cell
// answers AXValue with bullets, never the text, so nothing here may read the text through
// accessibility (it never does: it reads the field's `stringValue` in the process). And the
// text is a password or a key: for a secure field the follower keeps NO copy of it. The last
// look is kept as a fingerprint only (a hash with this process's own random seed), enough to
// tell a change from no change; the text goes from the field to the delegate (or the binding)
// and is never logged, printed or stored here. The same `.followsAccessibilityValue($text)`
// finds out by itself that its field is secure.
//
// A field bound to a NUMBER, `TextField(value:format:)`, has the fault too: an AX set leaves the
// number as it was. `.followsAccessibilityValue()` (no binding) covers it as a whole edit, the
// way typing the text and leaving the field does: the field's delegate hears
// `controlTextDidChange(_:)` and `controlTextDidEndEditing(_:)` (no movement, so no submit),
// parses the text itself and shows the number in its format, exactly as after typing it (a text
// that does not parse goes back to the number's, as after typing it; with only the first call a
// text that did not parse stayed and the app's later numbers were no longer shown). Its binding
// is never written here, and no format is applied here: a number has no text to compare, so the
// follower tells the app's own changes apart by where they come from. The app's text comes
// through the control's `stringValue` setter (its key-value observing fires), SwiftUI's text at
// the end of editing after `NSControl.textDidEndEditingNotification` or after the hand-on; all
// are taken as seen, never handed on. Only a change of the cell's alone (an AX set) is, so a
// value the app set more precisely than the format shows is never rounded by a look.

/// The decision: what the binding must take from the field, or nothing.
public struct TextFieldFollow: Equatable, Sendable {
    /// The last look: the text, or for a secure field only its fingerprint.
    private var seen: Seen
    /// A secure field's text is never kept.
    public let secure: Bool

    enum Seen: Equatable, Sendable { case text(String), fingerprint(Int) }

    public init(_ shown: String = "", secure: Bool = false) {
        self.secure = secure
        seen = Self.seen(shown, secure: secure)
    }

    /// What the field showed at the last look; nil for a secure field, whose text is not kept.
    public var lastSeen: String? {
        if case .text(let text) = seen { return text }
        return nil
    }

    /// A secure field's text as a fingerprint: Swift's hash, seeded at random for each process, so
    /// it says only whether two texts of this process differ, and nothing outside it.
    static func seen(_ text: String, secure: Bool) -> Seen {
        guard secure else { return .text(text) }
        var hasher = Hasher()
        hasher.combine(text)
        return .fingerprint(hasher.finalize())
    }

    /// The field shows `shown`, the binding holds `bound`. Only a change of the field's own (it
    /// shows something other than at the last look, and other than the binding) is taken; a new
    /// text in the binding that the field does not show yet is the app's, and is left alone.
    public mutating func adopt(shown: String, bound: String) -> String? {
        let now = Self.seen(shown, secure: secure)
        defer { seen = now }
        guard now != seen, shown != bound else { return nil }
        return shown
    }

    /// A field bound to a number: the app's own texts are taken as seen by `seenAsIs(_:)` when they
    /// come, so any other change of what it shows is the field's own.
    public mutating func adopt(shown: String) -> String? {
        let now = Self.seen(shown, secure: secure)
        defer { seen = now }
        return now != seen ? shown : nil
    }

    /// The field shows a text that is not to be handed on (the app's own, or SwiftUI's at the end of editing).
    public mutating func seenAsIs(_ shown: String) { seen = Self.seen(shown, secure: secure) }
}

public extension View {
    /// The binding follows a text that an assistive app sets as the field's AXValue (see above).
    /// For a `TextField` bound to `text`; put it on the field itself.
    /// A `SecureField` too: the follower sees that its field is secure and keeps no copy of the text.
    func followsAccessibilityValue(_ text: Binding<String>) -> some View {
        background(AXValueFollower(text: text))
    }

    /// The field's number follows a text an assistive app sets as its AXValue, parsed by the field
    /// itself as typing is (see above). For a `TextField(value:format:)`; put it on the field itself.
    func followsAccessibilityValue() -> some View {
        background(AXValueFollower())
    }
}

/// The view beside the field. Public for its tests.
public struct AXValueFollower: NSViewRepresentable {
    /// The string the field is bound to; nil for a field bound to a number.
    let text: Binding<String>?

    public init(text: Binding<String>) { self.text = text }
    /// For a `TextField(value:format:)`: the field's delegate parses the text, nothing is written here.
    public init() { text = nil }

    public func makeNSView(context: Context) -> AXValueFollowerView {
        let view = AXValueFollowerView()
        updateNSView(view, context: context)
        return view
    }

    public func updateNSView(_ view: AXValueFollowerView, context: Context) {
        if let text {
            view.read = { text.wrappedValue }
            view.write = { text.wrappedValue = $0 }
            view.number = false
        } else {
            view.read = { "" }
            view.write = { _ in }
            view.number = true
        }
    }
}

public final class AXValueFollowerView: NSView {
    var read: () -> String = { "" }
    var write: (String) -> Void = { _ in }
    /// A field bound to a number (`TextField(value:format:)`): only the delegate is told.
    var number = false
    private var follow = TextFieldFollow()
    private weak var field: NSTextField?
    private var observations: [NSKeyValueObservation] = []
    private var endOfEditing: NSObjectProtocol?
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
        observations = []; field = nil
        if let endOfEditing { NotificationCenter.default.removeObserver(endOfEditing) }
        endOfEditing = nil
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
        // (A number field's text is taken as seen when the editing ends, see `attach()`.)
        if field.currentEditor() != nil {
            if !number { _ = follow.adopt(shown: read(), bound: read()) }
            return nil
        }
        let shown = field.stringValue
        guard let taken = number ? follow.adopt(shown: shown) : follow.adopt(shown: shown, bound: read()) else { return nil }
        // The way typing hands it on: the delegate hears that the field's text changed (and reads
        // it from the field; a number field's delegate parses it). Only if it did not take it (a
        // field without SwiftUI's delegate) is a string binding written here.
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        if number {
            // A whole edit, as when the text is typed and the field left: parsed, and shown in the format.
            field.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: field))
            // What SwiftUI shows now, or on the next turn, is its own (the format): seen, not handed on.
            follow.seenAsIs(field.stringValue)
            DispatchQueue.main.async { [weak self, weak field] in
                MainActor.assumeIsolated {
                    guard let self, let field, field.currentEditor() == nil else { return }
                    self.follow.seenAsIs(field.stringValue)
                }
            }
        } else if read() != taken {
            write(taken)
        }
        return taken
    }

    private func attach() -> NSTextField? {
        guard let found = Self.field(under: self) else { return nil }
        field = found
        // A secure field (`SecureField`): its text is never kept, only a fingerprint of it.
        follow = TextFieldFollow(found.stringValue, secure: found is NSSecureTextField)
        // An AX set changes the cell's string, a programmatic one the control's: either is looked at
        // right after (on the next turn of the main queue, when the set is over), before the next
        // click or key, so a Save pressed straight after an AX set already has the text. Without
        // asking for values (nothing needs them, and a secure field's text is not copied into a change).
        // For a number field the control's change is the app's own text: taken as seen at once (it
        // comes after the cell's change in the same set, so the look queued by the cell finds nothing).
        observations = [found.observe(\.stringValue, options: []) { [weak self, weak found] _, _ in
            MainActorHop.run {
                guard let self, let found else { return }
                if self.number, found.currentEditor() == nil { self.follow.seenAsIs(found.stringValue) }
                DispatchQueue.main.async { MainActor.assumeIsolated { _ = self.check() } }
            }
        }]
        // A number field's text at the end of editing is SwiftUI's (the format applied to what was
        // typed): seen, not handed on, once SwiftUI has put it there (on the next turn).
        if number {
            endOfEditing = NotificationCenter.default.addObserver(forName: NSControl.textDidEndEditingNotification, object: found, queue: .main) { [weak self, weak found] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let found, found.currentEditor() == nil else { return }
                        self.follow.seenAsIs(found.stringValue)
                    }
                }
            }
        }
        // The cell is observed WITHOUT asking for values: while the field is edited,
        // `-[NSCell stringValue]` brings the cell up to date from the field editor by calling its own
        // setter, so an observer that asks for the new value reads `stringValue` inside its own
        // change and sets it again, without end (a stack overflow as soon as a focused field's text
        // is read). A change while the field is edited is the field editor's, which tells the
        // binding itself, so nothing is queued for it.
        if let cell = found.cell {
            observations.append(cell.observe(\.stringValue, options: []) { [weak self, weak found] _, _ in
                // At once on the main thread (where AppKit sets it), through the hop from any other.
                MainActorHop.run {
                    guard self != nil, found?.currentEditor() == nil else { return }
                    DispatchQueue.main.async { MainActor.assumeIsolated { _ = self?.check() } }
                }
            })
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
