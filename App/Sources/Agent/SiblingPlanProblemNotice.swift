import SwiftUI
import SparkKit

/// Why the last ⌘Z or ⇧⌘Z of a sibling's plan could not be done (SparkKit
/// `SiblingPlanStep.Problem`): in the shared notice area above the project, in the app's words,
/// until it is closed. A redo used to fail with a line in the log only (pass 9, error B: "The
/// file of upload … is no longer kept"), and the window said nothing.
struct SiblingPlanProblemNotice: View {
    let projectId: Project.ID

    static func shown(_ projectId: Project.ID) -> Bool { AgentController.shared.planProblems[projectId] != nil }

    var body: some View {
        if let message = AgentController.shared.planProblems[projectId] {
            HStack(alignment: .top, spacing: 8) {
                StatusLabel(.error, message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("siblingPlan.problem.text")
                Spacer(minLength: 8)
                NoticeCloseButton(help: L("uploadFailures.close"), spoken: L("siblingPlan.problem.close.spoken"),
                                  identifier: "siblingPlan.problem.dismiss") {
                    AgentController.shared.dismissPlanProblem(projectId)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("siblingPlan.problem")
        }
    }
}
