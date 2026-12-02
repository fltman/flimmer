import Foundation

// THE MARKS FOLLOW WHILE THE PROJECT IS OPEN.
//
// The report of missing files was read once, when the project opened: a file that was
// replaced by an upload, or came back, stayed marked until the project was opened again, and
// a file that went missing meanwhile was not marked. The server sends no event about files, so
// the report is read again at the moments something may have changed, never on a timer:
//
//   - the project (the app) becomes active again,
//   - an upload has finished (it may have replaced a file),
//   - a generation or an upscale has finished,
//   - the list of missing files is opened (it reads the report anyway; its answer is used).
//
// One read at a time: what happens during a read asks for one more when it ends, so the
// last change is never missed and two reads never race. Coming back to the app again and
// again within a few seconds reads once. `MissingMediaIndex(_:server:replacing:)` then makes
// the new index, and everything that shows a mark reads it from the session: the canvas, the
// timeline, the small panels; the project list gets `listCount`.

/// Decides when the report of missing files is read again. Pure: the caller does the reading.
public struct MissingMediaRefresh: Sendable, Equatable {
    public enum Trigger: String, Sendable, CaseIterable {
        case projectOpened, becameActive, uploadFinished, generationFinished, listOpened
        /// An agent trashed or restored an asset (`assets.delete`, `assets.restore`; block agentready).
        case assetsChanged
    }

    /// Becoming active within this many seconds of the last read does not read again.
    public static let activeSpacing: TimeInterval = 15

    public private(set) var isReading = false
    /// Something happened during the read: read once more when it ends.
    public private(set) var again = false
    public private(set) var lastRead: Date?

    public init() {}

    /// True: read the report now (and call `finished` when the answer is in).
    public mutating func request(_ trigger: Trigger, now: Date) -> Bool {
        if isReading {
            // The answer on its way may be from before what just happened.
            if trigger != .becameActive { again = true }
            return false
        }
        if trigger == .becameActive, let lastRead, now.timeIntervalSince(lastRead) < Self.activeSpacing { return false }
        isReading = true
        return true
    }

    /// The read has ended (with or without an answer). True: read once more, now.
    public mutating func finished(now: Date) -> Bool {
        lastRead = now
        if again { again = false; return true }
        isReading = false
        return false
    }
}

public extension Project {
    /// The project in the list after its report was read again: the new count, or the project
    /// as it is when no report has been read.
    func withMissingMedia(from index: MissingMediaIndex) -> Project {
        guard let count = index.listCount else { return self }
        var project = self
        project.missingMediaCount = count
        return project
    }
}
