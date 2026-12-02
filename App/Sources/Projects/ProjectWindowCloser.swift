import AppKit
import SwiftUI
import SparkKit

/// A project window asks before it closes with canvas changes the server has not taken (fix
/// block 1b, SparkKit `ProjectCloseGuard`): ⌘W and the red button reach `windowShouldClose`,
/// which hands the close to the guard of the project the window shows. The guard saves first and
/// closes the window itself (`close()`, which does not ask again) once that went through or the
/// user chose Stäng ändå.
///
/// SwiftUI owns the windows and their delegates, so each window gets a delegate of its own in
/// front of SwiftUI's (`Proxy`, as the Settings window has: `SettingsWindowCloser`): it answers
/// `windowShouldClose` and hands every other message to SwiftUI's delegate, which it holds.
@MainActor
enum ProjectWindowCloser {
    /// The windows' proxies (a window holds its delegate weakly), by window.
    private static var proxies: [ObjectIdentifier: Proxy] = [:]

    final class Proxy: NSObject, NSWindowDelegate {
        /// SwiftUI's own delegate: every message but `windowShouldClose` goes to it. Set once, and
        /// read by the Objective-C runtime's forwarding (always on the main thread for a window).
        nonisolated(unsafe) let original: NSWindowDelegate?
        weak var window: NSWindow?
        /// The guard of the project the window shows now (nil: the start page, nothing to ask).
        weak var closeGuard: ProjectCloseGuard?

        init(original: NSWindowDelegate?, window: NSWindow) {
            self.original = original
            self.window = window
            super.init()
        }

        nonisolated override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
        }

        nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
            original?.responds(to: aSelector) == true ? original : super.forwardingTarget(for: aSelector)
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            // Canvas changes not taken by the server: saved first, the question if that fails.
            if let closeGuard, !closeGuard.attempt({ [weak sender] in sender?.close() }) { return false }
            return original?.windowShouldClose?(sender) ?? true
        }
    }

    /// The project view is in `window` (or SwiftUI gave the window another delegate): its close
    /// goes through `closeGuard`.
    static func attach(_ window: NSWindow, closeGuard: ProjectCloseGuard) {
        proxies = proxies.filter { $0.value.window != nil }
        // The question comes forward in this window, also when asked for from another one.
        closeGuard.present = { [weak window] in
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
        if let proxy = window.delegate as? Proxy {
            proxy.closeGuard = closeGuard
            return
        }
        let proxy = Proxy(original: window.delegate, window: window)
        proxy.closeGuard = closeGuard
        proxies[ObjectIdentifier(window)] = proxy
        window.delegate = proxy
    }

    /// The project view left `window` (another project, or the start page): its guard no longer asks there.
    static func detach(_ window: NSWindow, closeGuard: ProjectCloseGuard) {
        if let proxy = window.delegate as? Proxy, proxy.closeGuard === closeGuard { proxy.closeGuard = nil }
    }
}

/// Hands the project's window to `ProjectWindowCloser` when the view lands in it, and again
/// whenever it becomes key (SwiftUI may have set its delegate again); lets go when it leaves.
struct ProjectWindowHook: NSViewRepresentable {
    let closeGuard: ProjectCloseGuard

    func makeNSView(context: Context) -> Reader { Reader(closeGuard: closeGuard) }
    func updateNSView(_ view: Reader, context: Context) {}

    final class Reader: NSView {
        let closeGuard: ProjectCloseGuard
        private weak var attached: NSWindow?
        private var observer: NSObjectProtocol?

        init(closeGuard: ProjectCloseGuard) {
            self.closeGuard = closeGuard
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            if let attached, attached !== window {
                ProjectWindowCloser.detach(attached, closeGuard: closeGuard)
                // The project left its window while its question showed: as Avbryt, so that a
                // sign-out or a switch of mode waiting for the answer goes on (and stops).
                closeGuard.dismissed()
            }
            attached = window
            guard let window else { return }
            ProjectWindowCloser.attach(window, closeGuard: closeGuard)
            let closeGuard = closeGuard
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated { if let window { ProjectWindowCloser.attach(window, closeGuard: closeGuard) } }
            }
        }
    }
}
