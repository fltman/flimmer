import Foundation
import Observation

/// What the animatic sheet edits before it is saved, with its own undo history (post 12):
/// every change is one named step in `undoManager` ("Ta bort shot", "Ändra ordning", "Ändra
/// längd"), which the sheet's Edit menu and ⌘Z act on (`UndoScopeRouter`). A quick series of
/// changes to the same thing (five clicks on a row's length stepper, a name being typed) is ONE
/// step, the way a gesture is (Glimmer's "Nudge", with a clock instead of a timer).
///
/// Saving keeps the history: a ⌘Z after Spara makes the draft unsaved again, as in a document.
/// Klar and Esc with something unsaved ask (`closeDecision`, the sheet's `closeGuard`).
@MainActor
@Observable
public final class AnimaticDraft {
    public struct State: Equatable, Sendable {
        public var name: String
        public var timeline: [Animatic.Entry]
        public var fps: Int
        public var radioPlayId: String?

        public init(name: String, timeline: [Animatic.Entry], fps: Int, radioPlayId: String?) {
            self.name = name
            self.timeline = timeline
            self.fps = fps
            self.radioPlayId = radioPlayId
        }

        public init(_ animatic: Animatic) {
            self.init(name: animatic.name, timeline: animatic.timeline, fps: animatic.fps, radioPlayId: animatic.radioPlayId)
        }
    }

    public private(set) var state: State
    /// What the server has (the last save, or what the sheet opened).
    public private(set) var saved: State
    @ObservationIgnored public let undoManager = UndoManager()
    @ObservationIgnored private let now: () -> Date

    /// The changes within this long of each other, to the same thing, are one step.
    public static let seriesWindow: TimeInterval = 1.5
    private enum SeriesKind: Equatable { case duration(row: Int), name }
    @ObservationIgnored private var series: (kind: SeriesKind, at: Date)?

    public init(saved: State, now: @escaping () -> Date = { .now }) {
        self.state = saved
        self.saved = saved
        self.now = now
    }

    public var isDirty: Bool { state != saved }

    public enum Close: Sendable, Equatable { case close, ask }
    /// What Klar and Esc do: close, or ask "Spara ändringarna?" first.
    public var closeDecision: Close { isDirty ? .ask : .close }

    // MARK: Changes (each one step)

    public func remove(at rows: IndexSet) {
        let rows = rows.filter { state.timeline.indices.contains($0) }
        guard !rows.isEmpty else { return }
        var next = state
        next.timeline.remove(atOffsets: IndexSet(rows))
        change(to: next, name: L("animatic.step.remove", count: rows.count))
    }

    public func move(from rows: IndexSet, to destination: Int) {
        var next = state
        next.timeline.move(fromOffsets: rows, toOffset: destination)
        change(to: next, name: L("animatic.step.reorder"))
    }

    public func insert(_ entries: [Animatic.Entry], at index: Int) {
        guard !entries.isEmpty else { return }
        var next = state
        next.timeline.insert(contentsOf: entries, at: max(0, min(index, next.timeline.count)))
        change(to: next, name: L("animatic.step.insert", count: entries.count))
    }

    /// A row's length. Clicks on the same row in quick succession are one step.
    public func setDuration(row: Int, _ seconds: Double) {
        guard state.timeline.indices.contains(row) else { return }
        var next = state
        next.timeline[row].duration = max(0.1, seconds)
        change(to: next, name: L("animatic.step.duration"), series: .duration(row: row))
    }

    public func setTransition(row: Int, _ transition: String?) {
        guard state.timeline.indices.contains(row) else { return }
        var next = state
        next.timeline[row].transition = transition
        change(to: next, name: L("animatic.step.transition"))
    }

    /// The name as it is typed: a word typed in one go is one step.
    public func rename(_ name: String) {
        var next = state
        next.name = name
        change(to: next, name: L("animatic.step.rename"), series: .name)
    }

    public func setFPS(_ fps: Int) {
        var next = state
        next.fps = fps
        change(to: next, name: L("animatic.step.fps"))
    }

    /// The radio play used as the sound (nil or "": none).
    public func setRadioPlay(_ id: String?) {
        var next = state
        next.radioPlayId = (id?.isEmpty ?? true) ? nil : id
        change(to: next, name: L("animatic.step.sound"))
    }

    /// Every row's picture and name from its shot as it is now. Returns how many changed.
    @discardableResult
    public func refreshImages(from store: ProjectStore) -> Int {
        var next = state
        var changed = 0
        next.timeline = state.timeline.map { entry in
            guard let shot = store.shot(entry.shotId) else { return entry }
            let fresh = entry.refreshed(from: shot)
            if fresh != entry { changed += 1 }
            return fresh
        }
        change(to: next, name: L("animatic.step.refreshImages"))
        return changed
    }

    /// Back to what is saved, as a step of its own (⌘Z brings the changes back).
    public func revert() {
        change(to: saved, name: L("animatic.step.revert"))
    }

    // MARK: Saving

    /// Saves through `write` (which gets what to save and returns what the server stored).
    /// The history stays. Throws what `write` throws; then the draft is still unsaved.
    public func save(_ write: (State) async throws -> State) async throws {
        let sent = state
        let stored = try await write(sent)
        saved = stored
        // What the server made of it (a trimmed name), when nothing else changed meanwhile.
        if state == sent { state = stored }
        series = nil
    }

    /// The draft follows what the server says the animatic is now, when nothing is unsaved
    /// (someone else saved it, or it was marked done).
    public func adopt(_ stored: State) {
        guard !isDirty else { saved = stored; return }
        saved = stored
        state = stored
    }

    // MARK: Steps

    private func change(to next: State, name: String, series kind: SeriesKind? = nil) {
        guard next != state else { return }
        let date = now()
        if let kind, let open = series, open.kind == kind, date.timeIntervalSince(open.at) <= Self.seriesWindow,
           undoManager.canUndo, !undoManager.isUndoing, !undoManager.isRedoing {
            // The same series: the step its first change registered takes it all back.
            state = next
            series = (kind, date)
            return
        }
        let before = state
        state = next
        series = kind.map { ($0, date) }
        register(back: before, name: name)
    }

    /// Registers the step that puts `back` back; running it registers the opposite.
    private func register(back: State, name: String) {
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: self) { draft in
                MainActor.assumeIsolated {
                    let current = draft.state
                    draft.state = back
                    draft.series = nil
                    draft.register(back: current, name: name)
                }
            }
            undoManager.setActionName(name)
        }
    }
}
