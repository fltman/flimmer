import Foundation
import CoreGraphics

// A FAILED UPLOAD SAYS SO IN FULL, WHERE IT CAN BE READ, UNTIL IT IS DISMISSED.
//
// The refusal of a dropped file ("Filen kunde inte läsas som film: den är tom, avbruten eller
// ingen filmfil. Exportera eller kopiera den igen från källan…") was shown as the window's
// subtitle: one line, cut off after forty characters, and it stayed there through every mode.
// Now the progress ("Laddar upp 3 filer…") is all the subtitle says; what failed is a list of
// its own, one entry per file with the file's name, shown in a notice above the project
// (`UploadFailureNotice` in the app): the whole text, selectable, announced once, and there
// until the user closes it or the next upload starts.

/// One file that was not added, and why (the text the user reads, in the app's language).
public struct UploadFailure: Sendable, Equatable, Identifiable {
    public let id: UUID
    /// The file's name; nil for a failure that is not about one file.
    public var fileName: String?
    public var message: String
    /// The same reason for an agent (the local agent API): English, whatever language the app
    /// runs in. Never shown to the user.
    public var agentReason: String

    public init(id: UUID = UUID(), fileName: String?, message: String, agentReason: String = UploadFailure.agentReasonNotGiven) {
        self.id = id
        self.fileName = fileName
        self.message = message
        self.agentReason = agentReason
    }

    /// What an agent is told when the place that failed gave no reason of its own.
    public static let agentReasonNotGiven = "The file was not added."

    /// "rotated.mov: Filen kunde inte läsas som film: …", or the message alone.
    public var line: String { fileName.map { "\($0): \(message)" } ?? message }
}

/// What failed in the last upload. Cleared when the next one starts, or when dismissed.
public struct UploadFailureList: Sendable, Equatable {
    public private(set) var items: [UploadFailure] = []

    public init() {}

    public var isEmpty: Bool { items.isEmpty }

    /// The next upload starts: what the last one said is no longer about what is on screen.
    public mutating func begin() { items = [] }
    public mutating func dismiss() { items = [] }

    /// `agent`: the same reason in English, for the agent API's answer.
    public mutating func add(fileName: String?, _ message: String, agent: String = UploadFailure.agentReasonNotGiven) {
        items.append(UploadFailure(fileName: fileName, message: message, agentReason: agent))
    }

    /// The failures on one line for an agent's error: English, each file with its reason.
    public var agentLine: String? {
        guard !items.isEmpty else { return nil }
        return "The upload failed: " + items.map { item in item.fileName.map { "\($0): \(item.agentReason)" } ?? item.agentReason }.joined(separator: " · ")
    }

    /// The agent API's `status` after an upload: English, whatever language the app runs in.
    /// Nil when nothing failed and nothing is still going.
    public func agentStatus(uploading: Bool) -> String? {
        if !items.isEmpty { return items.count == 1 ? "1 file was not added; see refused." : "\(items.count) files were not added; see refused." }
        return uploading ? "Flimmer is still working on the upload." : nil
    }

    /// "Uppladdningen misslyckades" for one, "3 filer kunde inte läggas till" for several.
    public var headline: String { Self.headline(items.count) }

    public static func headline(_ count: Int) -> String {
        count <= 1 ? L("upload.failed.headline") : L("upload.failed.headline.many", count: count)
    }

    /// Every entry on a line of its own.
    public var text: String { items.map(\.line).joined(separator: "\n") }

    /// What VoiceOver is told, once: the headline and every entry.
    public var spoken: String { isEmpty ? "" : "\(headline). \(items.map(\.line).joined(separator: " "))" }

    /// One line for a caller that has no notice to show (the agent API's answer), nil when
    /// nothing failed: "Uppladdningen misslyckades: <message>" for one file, as it always was,
    /// and every entry with its file's name for several.
    public var oneLine: String? {
        guard let first = items.first else { return nil }
        if items.count == 1 { return L("upload.failed.one", first.message) }
        return L("upload.failed.one", items.map(\.line).joined(separator: " · "))
    }
}

/// Where the files of ONE drop land, so that none covers another: pictures, films and 3D
/// models in a row to the right from the drop point, in the order they finish; sound stacked
/// downwards, below that row. (Each kind used to start at the drop point by itself, so a film
/// and a sound dropped together lay on top of each other.)
public struct CanvasDropCursor: Sendable, Equatable {
    public let origin: CGPoint
    public var gap: Double
    private var x: Double
    private var rowHeight: Double = 0
    private var stackY: Double?

    public init(at origin: CGPoint, gap: Double = 20) {
        self.origin = origin
        self.gap = gap
        self.x = origin.x
    }

    /// A FREE SPOT for a drop that has no point of its own (a script's, not a pointer's): the
    /// drop point nearest below `preferred` from which the drop's row, and everything to the
    /// right of it, is clear of what is on the canvas. The x stays; the y moves down past
    /// whatever is in the way, `gap` under it. So drops placed this way one after another stack
    /// downwards in the order they were made, and none covers another or anything else.
    ///
    /// `occupied`: the frames of the canvas's nodes. `height`: the room the drop needs (its row,
    /// and a sound stack under it). Frames wholly to the left of `preferred.x` are not in the way.
    public static func freeOrigin(near preferred: CGPoint, occupied: [CGRect], height: Double = 400, gap: Double = 20) -> CGPoint {
        // What can be in the way: frames that reach to the right of the drop point.
        let inTheWay = occupied.filter { $0.width > 0 && $0.height > 0 && $0.maxX > preferred.x }.sorted { $0.minY < $1.minY }
        var y = preferred.y
        // Each pass moves below the lowest frame the band crosses; frames are finite, so it ends.
        while let blocking = inTheWay.filter({ $0.minY < y + height && $0.maxY + gap > y }).map(\.maxY).max() {
            y = blocking + gap
        }
        return CGPoint(x: preferred.x, y: y)
    }

    /// The top-left corner for the next item in the row.
    public mutating func nextInRow(width: Double, height: Double) -> CGPoint {
        let point = CGPoint(x: x, y: origin.y)
        x += width + gap
        rowHeight = max(rowHeight, height)
        return point
    }

    /// The top-left corner for the next item of the stack under the row (under the drop point
    /// itself when the row is empty). The row must be finished first.
    public mutating func nextInStack(height: Double, gap stackGap: Double = 18) -> CGPoint {
        let y = stackY ?? (origin.y + (rowHeight > 0 ? rowHeight + gap : 0))
        stackY = y + height + stackGap
        return CGPoint(x: origin.x, y: y)
    }
}
