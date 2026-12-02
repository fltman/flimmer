#if DEBUG
import SwiftUI
import SparkKit
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "debug-status-gallery")

/// DEBUG BUILDS ONLY: every state (`StatusKind`) as a row, a band and a mark in one window, so
/// that a pass on screen can photograph an error, a warning and a note side by side, next to
/// the accent, in light and dark, without a server and without signing in.
///
///     -debugStatusGallery YES
///
/// Read from the ARGUMENT DOMAIN only (never a stored default, never the environment), and the
/// whole file is inside `#if DEBUG`: a Release build has neither the name nor the code, and
/// `Tools/lib/release-guard.zsh` refuses a released binary that has either.
enum DebugStatusGallery {
    /// The launch argument's name (given as two words: the name with a dash in front, then YES).
    static let argument = "debugStatusGallery"

    static let isRequested: Bool = {
        let requested = Self.isOn(UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[argument])
        if requested { log.notice("the status gallery is shown in this run instead of the app's own window") }
        return requested
    }()

    static func isOn(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return ["yes", "true", "1"].contains(text)
    }

    static func sample(_ kind: StatusKind) -> String {
        switch kind {
        case .error: L("statusGallery.sample.error")
        case .warning: L("statusGallery.sample.warning")
        case .info: L("statusGallery.sample.info")
        case .success: L("statusGallery.sample.success")
        case .progress: L("statusGallery.sample.progress")
        }
    }
}

struct DebugStatusGalleryView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(L("statusGallery.title")).font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("statusGallery.title")

                section(L("statusGallery.rows"), id: "rows") {
                    ForEach(StatusKind.allCases, id: \.self) { kind in
                        StatusLabel(kind, DebugStatusGallery.sample(kind))
                            .accessibilityIdentifier("statusGallery.row.\(kind.rawValue)")
                    }
                    // The accent beside the states: a link-like text and a filled button.
                    HStack(spacing: 12) {
                        Text(L("statusGallery.accentText")).foregroundStyle(Color.sparkAccent)
                        Button(L("statusGallery.accentButton")) {}.sparkProminentButton()
                            .accessibilityIdentifier("statusGallery.accentButton")
                    }
                }

                section(L("statusGallery.bands"), id: "bands") {
                    ForEach(StatusKind.allCases, id: \.self) { kind in
                        StatusBanner(kind, DebugStatusGallery.sample(kind)) {
                            Button(L("statusGallery.bandButton")) {}.sparkProminentButton().controlSize(.small)
                                .accessibilityIdentifier("statusGallery.band.button.\(kind.rawValue)")
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("statusGallery.band.\(kind.rawValue)")
                    }
                }

                section(L("statusGallery.marks"), id: "marks") {
                    HStack(spacing: 8) {
                        ForEach(StatusKind.allCases, id: \.self) { kind in
                            StatusChip(kind, kind.word).accessibilityIdentifier("statusGallery.mark.\(kind.rawValue)")
                        }
                        StatusChip(nil, L("statusGallery.neutral")).accessibilityIdentifier("statusGallery.mark.neutral")
                    }
                    Text(L("statusGallery.onPicture")).font(.caption).foregroundStyle(.secondary)
                    // One picture per row: five marks need the gallery's whole width.
                    VStack(spacing: 0) {
                        ForEach([Color.white, Color.gray, Color.black], id: \.self) { picture in
                            HStack(spacing: 6) {
                                ForEach(StatusKind.allCases, id: \.self) { kind in StatusChip(kind, kind.word, onImage: true) }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity)
                            .background(picture)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("statusGallery.marksOnPicture")
                    HStack(spacing: 14) {
                        StatusDot(kind: .success, filled: true, label: L("presence.status.online"))
                        StatusDot(kind: .progress, filled: false, label: StatusKind.progress.word)
                        PresenceDot(status: "online"); PresenceDot(status: "idle"); PresenceDot(status: "offline")
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("statusGallery.dots")
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.sparkWindowBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("statusGallery")
    }

    private func section<Content: View>(_ title: String, id: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("statusGallery.\(id)")
    }
}
#endif
