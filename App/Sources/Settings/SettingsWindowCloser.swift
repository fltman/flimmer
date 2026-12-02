import AppKit
import SwiftUI
import SparkKit

/// The Settings window asks before it closes with something unsaved (SparkKit
/// `SettingsCloseGuard`): ⌘W and the red button reach `windowShouldClose`, Esc in the window
/// (`.onExitCommand`) asks for the same close, and quitting asks the window's question first.
///
/// SwiftUI owns the window and its delegate. The window gets a delegate of its own in front of
/// SwiftUI's (`Proxy`): it answers `windowShouldClose` and hands every other message to SwiftUI's
/// delegate, which it holds, so that nothing SwiftUI does with the window changes.
@MainActor
enum SettingsWindowCloser {
    /// The id the window holds quit by while something is unsaved (`View.holdsQuit` in
    /// `AppSettingsView`, which writes it out).
    static let holdId = "settings.unsaved"

    private static weak var window: NSWindow?
    private static var proxy: Proxy?

    final class Proxy: NSObject, NSWindowDelegate {
        /// SwiftUI's own delegate: every message but `windowShouldClose` goes to it. Set once, and
        /// read by the Objective-C runtime's forwarding (always on the main thread for a window).
        nonisolated(unsafe) let original: NSWindowDelegate?

        init(original: NSWindowDelegate?) {
            self.original = original
            super.init()
        }

        nonisolated override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
        }

        nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
            original?.responds(to: aSelector) == true ? original : super.forwardingTarget(for: aSelector)
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            // With something unsaved the question comes first; Spara (once saved) and Släng close.
            let closeGuard = SettingsCloseGuard.shared
            if closeGuard.drafts.isDirty {
                closeGuard.attempt { [weak sender] in sender?.close() }
                return false
            }
            return original?.windowShouldClose?(sender) ?? true
        }
    }

    /// The Settings window has appeared (or SwiftUI gave it another delegate): it asks again.
    static func attach(_ found: NSWindow) {
        window = found
        if let delegate = found.delegate, delegate === proxy { return }
        let wrapper = Proxy(original: found.delegate)
        proxy = wrapper
        found.delegate = wrapper
    }

    /// Esc in the window: the same as ⌘W.
    static func requestClose() {
        window?.performClose(nil)
    }

    /// Before quitting: with something unsaved in Settings, the window comes forward with its
    /// question, and quitting waits for it. True when the question is showing (the caller stops,
    /// and `then` asks to quit again after Spara or Släng; Avbryt ends it).
    static func askBeforeQuit(then: @escaping @MainActor () -> Void) -> Bool {
        let closeGuard = SettingsCloseGuard.shared
        guard closeGuard.drafts.isDirty else { return false }
        if let window {
            window.makeKeyAndOrderFront(nil)
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
        NSApp.activate()
        closeGuard.attempt {
            // Saved or thrown away: nothing in Settings holds quit any more.
            QuitController.release(holdId)
            then()
        }
        return true
    }
}

/// Hands the Settings window to `SettingsWindowCloser` when the view lands in it, and again
/// whenever it becomes key (SwiftUI may have set its delegate again).
struct SettingsWindowHook: NSViewRepresentable {
    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) {}

    final class Reader: NSView {
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return }
            SettingsWindowCloser.attach(window)
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated { if let window { SettingsWindowCloser.attach(window) } }
            }
        }
    }
}
