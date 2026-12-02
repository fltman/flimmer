import SwiftUI
import SparkKit

/// The one question every export asks when files are missing (SparkKit `ExportPreflightModel`):
/// how many, which shots in which scenes, what it means for this export, and the choice to go
/// on or not. Shown over the view that asked (`host`), so a sheet asks over itself.
///
/// Every control has a stable identifier (a script presses by identifier, never by title):
/// `exportPreflight.continue`, `exportPreflight.cancel`; the texts are
/// `exportPreflight.headline`, `exportPreflight.message`, `exportPreflight.shots`.
struct ExportPreflightSheet: View {
    let question: ExportPreflightQuestion
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StatusLabel(.warning, question.headline)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("exportPreflight.headline")
            Text(question.message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("exportPreflight.message")
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(question.sceneLines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .textSelection(.enabled)
                .padding(8)
            }
            .scrollMoreCue()
            .frame(minHeight: 60, maxHeight: 220)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("exportPreflight.shots")
            HStack {
                Spacer()
                Button(ExportPreflightQuestion.cancelTitle, role: .cancel) { answer(false) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("exportPreflight.cancel")
                Button(question.kind.continueTitle) { answer(true) }
                    .sparkDefaultAction()
                    .accessibilityIdentifier("exportPreflight.continue")
            }
        }
        .padding(20)
        .frame(width: 520)
        // A container of its own: an identifier on a plain stack is handed to every child and
        // replaces theirs (seen on screen: no `exportPreflight.cancel`, every element `….sheet`).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exportPreflight.sheet")
    }
}

/// The views that ask: each shows the question over itself.
enum ExportPreflightHost {
    static let project = "project"
    static let storyboardPDF = "storyboardPDF"
    static let exportPresets = "exportPresets"
    static let animatic = "animatic"
}

extension View {
    /// Shows the export question over this view when this view (`host`) asked it. Closing the
    /// sheet any other way is "no".
    func exportPreflightQuestion(_ model: ExportPreflightModel, host: String) -> some View {
        appSheet(item: Binding(get: { model.question?.host == host ? model.question : nil },
                            set: { if $0 == nil, model.question?.host == host { model.answer(false) } })) { question in
            ExportPreflightSheet(question: question) { model.answer($0) }
        }
    }
}
