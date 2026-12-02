import Foundation

// A CONFIRMED QUIT CLOSES THE OPEN SHEETS THE WAY THEY CLOSE, THEN TERMINATES AS USUAL.
//
// AppKit does not terminate with a sheet up (`NSApp.terminate` never reaches the app delegate),
// and `NSWindow.endSheet` does not close a SwiftUI sheet: SwiftUI keeps its own state and the
// sheet stays. So ⌘Q with a sheet open always ended in the last resort, exit(0) after 1.5 s.
// Now every sheet in the app registers how SwiftUI closes it
// (its `dismiss`) while it is open (`OpenSheetRegistry`), and a confirmed quit closes them one
// at a time, the innermost first, each given a moment (`QuitSheetCloser`); a sheet that is not
// SwiftUI's (an alert or a panel AppKit attached) is ended with `endSheet` once the SwiftUI
// sheets are gone; and then the app terminates the usual way, through `applicationShouldTerminate`
// and the shared cleanup. The last resort stays, for when none of this happens.

/// The SwiftUI sheets that are open, in the order they appeared (the innermost last), each with
/// the way to close it. A sheet registers when it appears and leaves when it disappears.
@MainActor
public final class OpenSheetRegistry {
    public static let shared = OpenSheetRegistry()

    /// Innermost last.
    public private(set) var order: [UUID] = []
    private var closers: [UUID: @MainActor () -> Void] = [:]

    public init() {}

    public func opened(_ id: UUID, close: @escaping @MainActor () -> Void) {
        order.removeAll { $0 == id }
        order.append(id)
        closers[id] = close
    }

    public func closed(_ id: UUID) {
        order.removeAll { $0 == id }
        closers[id] = nil
    }

    /// Asks the sheet to close (SwiftUI's own dismiss); it leaves the list when it has gone.
    public func close(_ id: UUID) { closers[id]?() }

    public var isEmpty: Bool { order.isEmpty }
}

/// What a confirmed quit does next with the open sheets, asked a few times a second.
public struct QuitSheetCloser: Sendable, Equatable {
    /// How long one SwiftUI sheet gets to close before the next is asked.
    public static let waitPerSheet: TimeInterval = 0.75
    /// How long a sheet's window gets to leave by itself after the last SwiftUI sheet went
    /// (its closing animation), before what is left is ended with AppKit.
    public static let settle: TimeInterval = 0.3

    public enum Step: Sendable, Equatable {
        /// Close this SwiftUI sheet (`OpenSheetRegistry.close`).
        case close(UUID)
        /// A sheet is closing: ask again shortly.
        case wait
        /// No SwiftUI sheet is left (or one would not close): end the windows' remaining sheets with `endSheet`.
        case endRemainingSheets
        /// No sheet is left: terminate the usual way.
        case terminate
    }

    private var asked: UUID?
    private var askedAt: TimeInterval = 0
    private var gaveUp: Set<UUID> = []
    private var lastActivity: TimeInterval = 0
    private var endedRemaining = false

    public init() {}

    /// `swiftUISheets`: the registry's order (innermost last). `windowSheets`: the sheets attached
    /// to the app's windows now, SwiftUI's and AppKit's. `now`: seconds since the closing began.
    public mutating func step(swiftUISheets: [UUID], windowSheets: Int, now: TimeInterval) -> Step {
        if let top = swiftUISheets.last(where: { !gaveUp.contains($0) }) {
            if top == asked {
                if now - askedAt < Self.waitPerSheet { return .wait }
                // It did not close: leave it to AppKit and go on with the one behind it.
                gaveUp.insert(top)
                lastActivity = now
                return step(swiftUISheets: swiftUISheets, windowSheets: windowSheets, now: now)
            }
            asked = top
            askedAt = now
            lastActivity = now
            return .close(top)
        }
        if windowSheets == 0 || endedRemaining { return .terminate }
        if now - lastActivity < Self.settle { return .wait }
        endedRemaining = true
        return .endRemainingSheets
    }

    /// The longest the closing can take for `sheets` SwiftUI sheets (each refusing), the settle included.
    public static func longest(sheets: Int) -> TimeInterval {
        sheets > 0 ? Double(sheets) * waitPerSheet + settle : 0
    }
}
