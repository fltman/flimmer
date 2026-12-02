import SwiftUI
import AppKit
import SparkKit

// Media the server no longer has (SparkKit `MediaAvailability`, `MissingMediaIndex`): what is
// shown in place of a grey box or a black player. The words are SparkKit's, so that the mark,
// the placeholder, the sheet and VoiceOver all say the same.

/// The mark on a thumbnail whose original is gone: "Originalet finns inte kvar" along its
/// bottom edge, or, on a small thumbnail, the warning sign alone with the words as its help and
/// accessibility label. `compact` nil: the surface's own size decides (SparkKit
/// `MissingPanelMark`, the canvas's rule for when the words fit). Nothing for a file that is there.
private struct MissingMediaMark: ViewModifier {
    let availability: MediaAvailability?
    let compact: Bool?

    func body(content: Content) -> some View {
        if let availability {
            content.overlay {
                GeometryReader { geometry in
                    let mark = MissingPanelMark.choose(availability, size: geometry.size)
                    let small = compact ?? (mark.form == .symbol)
                    Group {
                        if small {
                            Image(systemName: MissingPanelMark.symbolName)
                                .font(geometry.size.height < 30 ? .system(size: 8) : .caption)
                                .padding(geometry.size.height < 30 ? 1.5 : 3)
                        } else {
                            Label(mark.words, systemImage: MissingPanelMark.symbolName)
                                .font(.caption.weight(.semibold))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .foregroundStyle(.white)
                    .background(.black.opacity(0.72), in: .rect(cornerRadius: small ? 4 : 0))
                    .padding(small ? (geometry.size.height < 30 ? 1 : 3) : 0)
                    .help(mark.help)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(mark.spoken)
                    .accessibilityIdentifier(MissingMediaMarkIdentifier.mark)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: small ? .bottomTrailing : .bottom)
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Marks a thumbnail whose original the server no longer has. Nil: nothing is added.
    /// `compact`: true the sign alone, false the words, nil by the thumbnail's size.
    func missingMediaMark(_ availability: MediaAvailability?, compact: Bool? = nil) -> some View {
        modifier(MissingMediaMark(availability: availability, compact: compact))
    }
}

/// In place of a thumbnail when nothing is left of the file: the words where they fit, else
/// the sign alone with the words as help and accessibility label. Never an empty grey surface.
struct MissingMediaTile: View {
    var availability: MediaAvailability = .missing
    /// Decided by a grid for all its cells (`MissingPanelMark.gridForms`); nil: by this
    /// surface's own size.
    var form: MissingPanelMark.Form? = nil

    var body: some View {
        GeometryReader { geometry in
            let mark = MissingPanelMark.choose(availability, size: geometry.size)
            Group {
                if (form ?? mark.form) == .words {
                    Text(mark.words)
                        .font(.caption2).multilineTextAlignment(.center).lineLimit(mark.lines + 1)
                        .minimumScaleFactor(0.85).padding(3)
                } else {
                    Image(systemName: MissingPanelMark.symbolName)
                        .font(min(geometry.size.width, geometry.size.height) < 30 ? .system(size: 9) : .caption)
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary)
            .help(mark.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(mark.spoken)
            .accessibilityIdentifier("media.missingTile")
        }
    }
}

/// A picture in a small panel (a row, a cell, a reference, a take) that says when its file is
/// gone: the thumbnail with the mark when only that is left, the tile when nothing is. `shown`
/// is the address the panel shows of a file that is there; a missing original is never asked for.
struct PanelThumbnail<Placeholder: View>: View {
    let availability: MediaAvailability?
    let shown: String?
    let resolveURL: (String) -> URL?
    /// True: the picture fills the surface the caller frames (and is clipped to it). False: it
    /// is fitted, and keeps its own shape.
    var fills = true
    @ViewBuilder var placeholder: () -> Placeholder

    var body: some View {
        if availability == .missing {
            MissingMediaTile()
        } else {
            let path = MissingPanelMark.path(shown: shown, availability: availability)
            let url = path.flatMap { $0.hasPrefix("data:") ? URL(string: $0) : resolveURL($0) }
            if fills {
                Color.clear
                    .overlay { AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { placeholder() } }
                    .clipped()
                    .missingMediaMark(availability)
            } else {
                AsyncImage(url: url) { $0.resizable().scaledToFit().missingMediaMark(availability) } placeholder: { placeholder() }
            }
        }
    }
}

/// In place of a player or a full-size picture: the thumbnail if there is one, and the words
/// (what is missing, and what can be done). Never a black player.
struct MissingMediaPlaceholder: View {
    let availability: MediaAvailability
    let isVideo: Bool
    let resolveURL: (String) -> URL?

    var body: some View {
        VStack(spacing: 12) {
            if let thumbnail = availability.thumbnail, let url = resolveURL(thumbnail) {
                AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                    .clipShape(.rect(cornerRadius: 6))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: isVideo ? "film" : "photo")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            StatusLabel(.warning, availability.message(isVideo: isVideo))
                .font(.callout)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.regularMaterial, in: .rect(cornerRadius: 8))
                .frame(maxWidth: 560)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("media.missingPlaceholder")
    }
}

/// A report of missing files that has just been read, told to the open project (its marks
/// follow without the project being opened again).
enum MissingMediaNews {
    static let read = Notification.Name("flimmer.missingMedia.read")

    static func post(_ report: ProjectMissingMedia, projectId: String) {
        NotificationCenter.default.post(name: read, object: nil, userInfo: ["projectId": projectId, "report": report])
    }

    static func report(in note: Notification, projectId: String) -> ProjectMissingMedia? {
        guard note.userInfo?["projectId"] as? String == projectId else { return nil }
        return note.userInfo?["report"] as? ProjectMissingMedia
    }
}

/// The list of a project's missing originals (from the project browser's mark, and Arkiv):
/// every file as a row that tells it apart (SparkKit `MissingMediaRows`: the thumbnail when one
/// is left, the name when it is not a generic one, else the start of the prompt, else the kind
/// and the day), grouped by the scene it is used in, and what the user can do. Nothing here
/// changes anything.
struct MissingMediaSheet: View {
    let api: APIClient
    let projectId: String
    let projectName: String
    /// The report the sheet has just read (the newest there is): for whoever shows marks.
    var onRead: (ProjectMissingMedia) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var report: ProjectMissingMedia?
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(report.map { MissingMediaText.headline($0.total) } ?? L("missingFiles.title"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("missingMedia.headline")
            Text(projectName).font(.subheadline).foregroundStyle(.secondary)
            if let error {
                StatusLabel(.error, error, prominent: false)
            } else if !loaded {
                ProgressView().frame(maxWidth: .infinity)
            } else if let report, report.total > 0 {
                let groups = MissingMediaRows.groups(report)
                Text(MissingMediaText.explanation)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6, pinnedViews: [.sectionHeaders]) {
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.rows) { row in MissingMediaRowView(row: row, resolveURL: api.resolveMediaURL) }
                            } header: {
                                Text("\(group.title) (\(group.rows.count))")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 4).padding(.horizontal, 8)
                                    .background(.regularMaterial)
                                    .accessibilityAddTraits(.isHeader)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
                .frame(minHeight: 160, maxHeight: 380)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("missingMedia.list")
            } else {
                Text(report == nil ? L("missingFiles.serverTooOld") : L("missingFiles.none"))
                    .foregroundStyle(.secondary)
            }
            HStack {
                if let report, report.total > 0 {
                    Button(L("missingFiles.copyList")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(MissingMediaRows.text(MissingMediaRows.groups(report)), forType: .string)
                    }
                    .accessibilityIdentifier("missingMedia.copy")
                }
                Spacer()
                Button(L("common.done")) { dismiss() }.sparkDefaultAction()
                    .accessibilityIdentifier("missingMedia.done")
            }
        }
        .padding(20)
        .frame(width: 600)
        .task {
            do {
                report = try await api.projectMissingMedia(projectId)
                if let report { onRead(report) }
            } catch { self.error = UserFacingError.message(for: error) }
            loaded = true
        }
    }
}

/// One file of the list: the thumbnail that is left (or the kind's symbol), what tells the
/// file apart, what is left of it, and where it is used. One element for assistive apps.
struct MissingMediaRowView: View {
    let row: MissingMediaRow
    let resolveURL: (String) -> URL?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if let thumbnail = row.thumbnail, let url = resolveURL(thumbnail) {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                } else {
                    Image(systemName: row.isVideo ? "film" : "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: 40)
            .background(.quaternary, in: .rect(cornerRadius: 4))
            .clipShape(.rect(cornerRadius: 4))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.callout.weight(.medium)).lineLimit(2)
                Text("\(row.kindAndDate) · \(row.state)").font(.caption).foregroundStyle(.secondary)
                Text(row.usedText).font(.caption).foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.line)
        .accessibilityIdentifier("missingMedia.row")
    }
}

/// A thumbnail in the asset library: the picture, or the thumbnail that is left with the mark
/// "Originalet finns inte kvar", or (when nothing is left) the words in its place. A file that
/// is gone is never asked for.
struct LibraryThumbnail: View {
    let availability: MediaAvailability?
    let path: String
    let isVideo: Bool
    let resolveURL: (String) -> URL?

    var body: some View {
        PanelThumbnail(availability: availability, shown: path, resolveURL: resolveURL) {
            Image(systemName: isVideo ? "film" : "photo").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The identifier of the mark of a missing file, wherever it is drawn: on a thumbnail in a
/// panel (`MissingMediaMark`) and on a canvas node (`CanvasAccessibility.swift`).
enum MissingMediaMarkIdentifier {
    static let mark = "media.missingMark"
}
