import Foundation

// QUIT ALWAYS WORKS.
//
// "Avsluta Flimmer" (⌘Q) with a sheet open did nothing: the app stayed, and nothing said why.
// On macOS Quit is the user's to give at any time. A sheet is not a reason to stay: a sheet
// is a question the user has not answered, and quitting answers it with "not now". The one
// reason to stop and ASK is work that would be lost and that the user has not been told
// about: an edit that is not saved, an upload or an export that is still going.
//
// THE RULE, as one function (`QuitPolicy.decide`):
//  - nothing held: quit, closing every open sheet on the way;
//  - something held: ask once, naming each thing ("Avsluta ändå" / "Avbryt"). Sheets stay
//    open while the question is up, so "Avbryt" leaves the app exactly as it was;
//  - never "do nothing".
//
// The app's side (`QuitController`): the Quit command is the app's own, so it is enabled
// whatever window or sheet has the keyboard; it decides, asks if it must, ends the sheets and
// only then terminates. A quit that comes another way (the Dock, logging out) reaches
// `applicationShouldTerminate`, which makes the same decision.

/// Work that quitting would lose. A view declares it while it is true (`View.holdsQuit`).
public struct QuitHold: Sendable, Hashable, Identifiable {
    public var id: String
    /// What it is, as one sentence in the question: "Arbetsytans inställningar har ändringar som inte är sparade."
    public var summary: String

    public init(id: String, summary: String) {
        self.id = id
        self.summary = summary
    }
}

public enum QuitDecision: Sendable, Equatable {
    /// Quit now. `closingSheets`: how many open sheets are closed on the way.
    case quit(closingSheets: Int)
    /// Ask first: these would be lost.
    case ask([QuitHold])
}

public enum QuitPolicy {
    /// See the top of this file. `openSheets`: sheets attached to the app's windows, counted
    /// with the sheets on those sheets. They never decide anything; they are only closed.
    public static func decide(holds: [QuitHold], openSheets: Int) -> QuitDecision {
        var seen = Set<String>()
        let unique = holds.filter { seen.insert($0.id).inserted }
        return unique.isEmpty ? .quit(closingSheets: max(0, openSheets)) : .ask(unique)
    }

    public static var question: String { L("quit.question") }
    public static var quitAnyway: String { L("quit.anyway") }
    public static var cancel: String { L("common.cancel") }

    /// The question's text: every held thing on a line of its own, and what quitting does to it.
    public static func message(_ holds: [QuitHold]) -> String {
        // The number is not written out, so the two forms are two keys.
        (holds.map(\.summary) + [holds.count == 1 ? L("quit.lost.one") : L("quit.lost.many")])
            .joined(separator: "\n")
    }
}

// ONCE THE USER HAS SAID "AVSLUTA ÄNDÅ", THE APP QUITS. FOR CERTAIN.
//
// Seen in a live pass: with unsaved changes in a sheet, the question was answered "Avsluta ändå",
// the question closed, and the app kept running with the sheet open. The confirmed path ended
// the sheets first and then asked AppKit to terminate; whichever of the two did not do its part,
// nothing came after it. Now the decision is recorded first and kept (nobody is asked a second
// time, and it is never taken back), the termination does not wait for a sheet to end, and a
// watch follows it: if AppKit has not come as far as asking the app delegate, or the reply the
// delegate is waiting to give (the local helper stopping) does not come, the app stops what it
// must stop and exits by itself.

/// What the watch does next for a confirmed quit.
public enum QuitWatchStep: Sendable, Equatable {
    /// Nothing yet: not confirmed, or the termination has had too little time.
    case wait
    /// AppKit has not terminated: stop what must be stopped (the local helper) and exit.
    case finishWithoutAppKit
}

/// How far a quit has come. Lives for the rest of the process once confirmed.
public struct QuitProgress: Sendable, Equatable {
    /// How long AppKit gets to reach `applicationShouldTerminate` after the confirmation.
    public static let reachDelegateWithin: TimeInterval = 1.5
    /// How long a termination that waits for the local helper to stop may take in all: longer
    /// than the helper's own stop at its slowest (`LocalServer.Timing.longestStop`: a shutdown
    /// request with 12 s of grace, SIGTERM with 4 s, SIGKILL with 5 s). It was 12 s, the shutdown
    /// request's grace alone, so a helper that used its time was taken for a termination that did
    /// not finish, and the last resort was logged when nothing was
    /// wrong. Before the helper stops, the open projects' canvas changes are
    /// saved, waited for at most `QuitCleanup.saveCanvasesWithin` (8 s):
    /// counted in too, 21 + 8 + 1 = 30 s.
    public static let finishWithin: TimeInterval = LocalServer.Timing().longestStop + QuitCleanup.saveCanvasesWithin + 1
    /// How long the shared cleanup (`QuitCleanup`) may take in the last resort before the
    /// process exits anyway: longer than the canvas saves' limit and the local helper's own stop
    /// at its slowest together.
    public static let cleanupWithin: TimeInterval = LocalServer.Timing().longestStop + QuitCleanup.saveCanvasesWithin + 3

    /// The user has chosen to quit (or nothing was held): never asked again, never undone.
    public private(set) var confirmed = false
    /// `applicationShouldTerminate` has been asked after the confirmation.
    public private(set) var delegateReached = false
    /// The SwiftUI sheets the quit is closing before it terminates (`QuitSheetCloser`): AppKit
    /// gets that much longer to reach the delegate.
    public private(set) var closingSheets = 0

    public init() {}

    public mutating func confirm() { confirmed = true }
    public mutating func reachDelegate() { if confirmed { delegateReached = true } }
    /// The quit closes `count` SwiftUI sheets first (once; a later call does not add more time).
    public mutating func closeSheets(_ count: Int) { if confirmed, closingSheets == 0 { closingSheets = max(0, count) } }

    /// How long after the confirmation AppKit may take to reach `applicationShouldTerminate`.
    public var reachDelegateDeadline: TimeInterval { Self.reachDelegateWithin + QuitSheetCloser.longest(sheets: closingSheets) }

    /// True while a quit must still ask (`QuitPolicy.decide`); false for good once confirmed.
    public var mustDecide: Bool { !confirmed }

    /// What to do `elapsed` seconds after the confirmation, the app still running.
    public func step(elapsed: TimeInterval) -> QuitWatchStep {
        guard confirmed else { return .wait }
        return elapsed >= (delegateReached ? Self.finishWithin : reachDelegateDeadline) ? .finishWithoutAppKit : .wait
    }
}
