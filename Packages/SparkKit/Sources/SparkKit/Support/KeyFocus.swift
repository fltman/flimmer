#if canImport(AppKit)
import AppKit

/// What has the keyboard in a window, as far as a key that the whole window watches is concerned
/// (keys that hold for the whole window never take keys from a focused
/// control). The timeline's monitor (`TimelineScreen.installKeys`) asks this before it
/// takes ⌫, ← →, Home, End, Esc or ⌥↑ ⌥↓ ⌥T.
public enum KeyFocus: Equatable, Sendable {
    /// Nothing in particular (the window, or a view that does not take keys): the window's keys apply.
    case free
    /// Text is being typed or selected: a field, a text view, a search field.
    case text
    /// A control that moves with the arrow keys or deletes with ⌫: a slider, a stepper, a list or
    /// table, a collection, a segmented control, a pop-up menu, a date picker.
    case control

    /// Sorts the first responder.
    @MainActor
    public static func of(_ responder: NSResponder?) -> KeyFocus {
        guard let responder else { return .free }
        // A field being edited has the window's field editor (an NSTextView) as first responder.
        if responder is NSText { return .text }
        if responder is NSTextField || responder is NSTokenField { return .text }
        // A list or table (SwiftUI's List is one), and a radio group (an NSMatrix).
        if responder is NSTableView || responder is NSCollectionView || responder is NSBrowser || responder is NSMatrix { return .control }
        if responder is NSSlider || responder is NSStepper || responder is NSSegmentedControl
            || responder is NSPopUpButton || responder is NSDatePicker || responder is NSColorWell || responder is NSLevelIndicator {
            return .control
        }
        // A push button or a checkbox does not use those keys, nor does a view that is not a control.
        return .free
    }

    /// The window-wide key monitor may take the key: only when no text field, text view or
    /// control that uses those keys has the keyboard. Otherwise the key goes on to it.
    public var windowKeysApply: Bool { self == .free }

    /// A click on the timeline's tracks gives the keys back to the timeline when a control
    /// elsewhere (the inspector's list) still has them, as a click on a view that takes keys
    /// would. A text field keeps them: a click does not end typing.
    public var clickOnTheTimelineTakesTheKeys: Bool { self == .control }
}
#endif
