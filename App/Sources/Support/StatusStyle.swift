import SwiftUI
import SparkKit

/// A shot's status as one of the window's states (`StatusKind`), shared by storyboard, shot
/// list, timeline strip and detail: the colour and the symbol are the state's, never the
/// accent's orange, so a status never reads as "selected". Godkänd and Klar are both a success;
/// the word tells them apart, and the word is always there (a mark, a column's heading, a menu
/// row, or a dot's help and spoken label).
extension ShotStatus {
    var kind: StatusKind? {
        switch self {
        case .none: nil
        case .inProgress: .progress
        case .needsReview: .warning
        case .approved, .done: .success
        }
    }

    var color: Color { kind?.color ?? .secondary }
}

/// A status capsule. Shots without a status show nothing (no ”Ingen” badge).
struct StatusBadge: View {
    let status: ShotStatus
    /// On top of an image: white text on a black plate, the symbol in the state's colour.
    /// (It was white text on the status colour: 1.9 to 4.0:1.)
    var onImage = false

    var body: some View {
        if status != .none {
            StatusChip(status.kind, status.title, onImage: onImage, spoken: L("status.spoken", status.title))
        }
    }
}
