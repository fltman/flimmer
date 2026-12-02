import SwiftUI
import SparkKit

/// "Bildfrekvens" and "Upplösning": the project's format, the same two controls wherever they
/// are shown (Projektinställningar and the render sheet). They are the project's, not a
/// window's: a change is shown at once (timecode, frame stepping), saved to the server and
/// sent to everyone else who has the project open. Owners and editors change them; a viewer
/// (and anyone while the project is offline) sees the values.
struct ProjectFormatControls: View {
    let session: ProjectSession
    @State private var saving = false

    private var format: ProjectFormat { session.store.format }

    var body: some View {
        if session.canEdit {
            // action: sheets.projektetsBildfrekvensOchUpplosning
            Picker(L("projectSettings.frameRate"), selection: Binding(get: { format.rate }, set: { rate in
                var next = format
                next.rate = rate
                save(next)
            })) {
                ForEach(format.rateChoices) { rate in
                    Text(rate.title).tag(rate).accessibilityLabel(rate.spoken)
                }
            }
            .accessibilityLabel(L("projectSettings.frameRate.spoken"))
            .accessibilityValue(format.rate.spoken)
            .accessibilityHint(L("projectSettings.frameRate.hint"))
            .accessibilityIdentifier("project.frameRate")
            .help(L("projectSettings.frameRate.help"))
            // action: sheets.projektetsBildfrekvensOchUpplosning
            Picker(L("projectSettings.resolution"), selection: Binding(get: { format.size }, set: { size in
                var next = format
                next.size = size
                save(next)
            })) {
                ForEach(format.sizeChoices) { size in
                    Text(size.menuTitle).tag(size).accessibilityLabel(size.spoken)
                }
            }
            .accessibilityLabel(L("projectSettings.resolution.spoken"))
            .accessibilityValue(format.size.spoken)
            .accessibilityHint(L("projectSettings.resolution.hint"))
            .accessibilityIdentifier("project.resolution")
            .help(L("projectSettings.resolution.help"))
        } else {
            LabeledContent(L("projectSettings.frameRate"), value: format.rate.title)
                .accessibilityElement(children: .ignore)
                // The value is in the label too: a plain element's value is not read everywhere.
                .accessibilityLabel(L("projectSettings.frameRate.spokenValue", format.rate.spoken))
                .accessibilityValue(format.rate.spoken)
                .accessibilityHint(readOnlyReason)
                .accessibilityIdentifier("project.frameRate")
            LabeledContent(L("projectSettings.resolution"), value: format.size.menuTitle)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("projectSettings.resolution.spokenValue", format.size.spoken))
                .accessibilityValue(format.size.spoken)
                .accessibilityHint(readOnlyReason)
                .accessibilityIdentifier("project.resolution")
        }
    }

    /// Why the values cannot be changed here.
    private var readOnlyReason: String {
        session.isOffline ? L("projectSettings.readOnly.hint.offline") : L("projectSettings.readOnly.hint.viewer")
    }

    private func save(_ format: ProjectFormat) {
        Task { await session.store.setFormat(format) }
    }
}

/// What the format means, under the controls.
struct ProjectFormatFootnote: View {
    let session: ProjectSession

    var body: some View {
        let rate = session.store.format.rate
        VStack(alignment: .leading, spacing: 4) {
            if session.canEdit {
                Text(L("projectSettings.note"))
            } else {
                Text(session.isOffline ? L("projectSettings.readOnly.offline")
                                       : L("projectSettings.readOnly.viewer"))
            }
            if rate.isNTSC {
                Text(L("projectSettings.nonDropNote", rate.label, "\(rate.timebase)"))
            }
        }
    }
}

/// Projektinställningar: the project's format.
struct ProjectSettingsSheet: View {
    let session: ProjectSession

    var body: some View {
        Form {
            Section {
                ProjectFormatControls(session: session)
            } header: {
                Text(L("projectSettings.format"))
            } footer: {
                ProjectFormatFootnote(session: session)
            }
            if let error = session.store.lastError {
                Section {
                    StatusLabel(.error, error)
                        .accessibilityIdentifier("project.settings.error")
                }
            }
        }
        .formStyle(.grouped)
        .toolSheet(L("projectSettings.title"), subtitle: session.project.name, size: .small)
    }
}
