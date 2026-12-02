import Foundation

/// The banner above the prompt bar that says why it cannot send (no models, no keys, a missing
/// key): it could not be closed, and took the board's room for as long as the block lasted.
/// Now the user can hide it; it stays hidden for the same block, and
/// comes back when the block goes and another comes. Send stays off with the reason as its help.
public struct PromptBlockedNotice: Equatable, Sendable {
    /// What blocks the bar: the workspace's availability, or a key this Mac lacks.
    public enum Block: Hashable, Sendable {
        case availability(GenerationAvailability)
        case missingKey(MissingProviderKey)
    }

    public private(set) var block: Block?
    private var hidden: Block?

    public init() {}

    public mutating func update(_ availability: GenerationAvailability) {
        update(availability.isReady ? nil : .availability(availability))
    }

    public mutating func update(_ block: Block?) {
        // Not blocked any more: the next block shows the banner again.
        if block == nil { hidden = nil }
        self.block = block
    }

    /// The banner stands above the field.
    public var isShown: Bool { block != nil && hidden != block }
    /// It can be hidden whenever it says something.
    public var canHide: Bool { block != nil }

    public mutating func hide() { hidden = block }
    public mutating func show() { hidden = nil }

    /// The send button's help while the bar is blocked by the workspace (the bar's own text for a missing key).
    public var sendHelp: String? {
        if case .availability(let availability) = block { availability.message } else { nil }
    }
}
