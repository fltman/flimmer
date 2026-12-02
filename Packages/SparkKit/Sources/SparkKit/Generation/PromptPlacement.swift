import Foundation

/// What put a text in the prompt bar, for the line that offers the way back.
public enum PromptSource: String, Sendable, CaseIterable {
    case copilot, history, promptInfo, lookDev, shot, failedJob
}

/// The way back after something else replaced what the user had typed in the prompt bar:
/// "Prompten från historiken ersatte det du skrev. [Ta tillbaka]". It holds
/// only while the bar reads as it was set: an edit since would be thrown away by taking back.
public struct PromptTakeBack: Equatable, Sendable {
    public let previous: String
    public let placed: String
    public let source: PromptSource

    public init(previous: String, placed: String, source: PromptSource) {
        self.previous = previous
        self.placed = placed
        self.source = source
    }

    /// One sentence per source, from the catalog (both languages).
    public var line: String {
        switch source {
        case .copilot: L("promptPlacement.replaced.copilot")
        case .history: L("promptPlacement.replaced.history")
        case .promptInfo: L("promptPlacement.replaced.promptInfo")
        case .lookDev: L("promptPlacement.replaced.lookDev")
        case .shot: L("promptPlacement.replaced.shot")
        case .failedJob: L("promptPlacement.replaced.failedJob")
        }
    }

    /// Only as long as the bar still reads as it was set.
    public func isValid(forCurrent text: String) -> Bool { text == placed }
}

/// The one way into the prompt bar from anything but the keyboard (`PromptBarModel.offer`):
/// an empty bar is simply filled; one with text is replaced, with a way back. Nothing here
/// sends or costs anything.
public enum PromptPlacement {
    public static func offer(_ new: String, into current: String, from source: PromptSource) -> (text: String, takeBack: PromptTakeBack?) {
        if current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || current == new { return (new, nil) }
        return (new, PromptTakeBack(previous: current, placed: new, source: source))
    }

    /// What to fill an empty bar with after `job` failed: what the user typed for it (not the
    /// prompt with the style and the camera added). Nil when the bar has text (the job's card
    /// has "Lägg tillbaka prompten" instead), or when the job was not typed in the bar.
    public static func refill(after job: GenerationCoordinator.Job, current: String) -> String? {
        guard case .failed = job.status, let typed = job.typedPrompt,
              !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return typed
    }
}
