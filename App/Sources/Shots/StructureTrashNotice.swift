import SwiftUI
import SparkKit

/// A change to the project's structure that was not the user's own, until the user closes it:
/// the scene the user had open was put in the trash by someone else ("Scenen togs bort av
/// Anna. Den ligger i papperskorgen."). What a sibling app restored is not said here any more:
/// every change a sibling asks for is in the one notice at the top (`SiblingRequestNoticeView`).
struct StructureTrashNotice: View {
    let editor: StructureTrashEditor

    var body: some View {
        if let notice = editor.notice {
            HStack(spacing: 10) {
                Image(systemName: "trash").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(notice.text)
                    .accessibilityLabel(notice.spoken)
                    .accessibilityIdentifier("structureTrash.notice.text")
                // action: shotInspector.lasaOchStangaTogsBort
                Button(L("common.ok")) { editor.dismissNotice() }
                    .frame(minWidth: NoticeAreaMetrics.minimumHitSide, minHeight: NoticeAreaMetrics.minimumHitSide)
                    .accessibilityLabel(L("uploadFailures.close"))
                    .accessibilityIdentifier("structureTrash.notice.dismiss")
            }
            .padding(12).glassEffect(in: .rect(cornerRadius: 12)).padding(.top, 60)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("structureTrash.notice")
        }
    }
}

/// A ⌘Z of a shot change that was skipped because someone else changed the shots since
/// (`ShotEditor.notice`), until the user closes it.
struct ShotEditNotice: View {
    let editor: ShotEditor

    var body: some View {
        if let notice = editor.notice {
            HStack(spacing: 10) {
                StatusSymbol(.warning)
                Text(notice)
                    .accessibilityIdentifier("shotEdit.notice.text")
                // action: shotInspector.stangaNotisenOmEttOverhoppat
                Button(L("common.ok")) { editor.dismissNotice() }
                    .frame(minWidth: NoticeAreaMetrics.minimumHitSide, minHeight: NoticeAreaMetrics.minimumHitSide)
                    .accessibilityLabel(L("uploadFailures.close"))
                    .accessibilityIdentifier("shotEdit.notice.dismiss")
            }
            .padding(12).glassEffect(in: .rect(cornerRadius: 12)).padding(.top, 60)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shotEdit.notice")
        }
    }
}
