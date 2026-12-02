import Foundation
import Testing
@testable import SparkKit

/// The sheet for a project that went to the trash
/// has Återställ when the user put it there, and an agent folder is not taken away without a
/// question.
@MainActor
@Suite(.swedish) struct SmallDeletionsTests {
    @Test func ettProjektJagLadeIPapperskorgenGårAttTaTillbakaFrånArket() async throws {
        let mine = ProjectTrashedNotice(ProjectTrashChange(projectId: "p", name: "Roswell", byUserId: "u1", byName: "Sam Berg"),
                                        fallbackName: "Roswell", myUserId: "u1", unsaved: .none)
        #expect(mine.offersRestore, "den som själv flyttade projektet får Återställ")
        let theirs = ProjectTrashedNotice(ProjectTrashChange(projectId: "p", name: "Roswell", byUserId: "u2", byName: "Kim"),
                                          fallbackName: "Roswell", myUserId: "u1", unsaved: .none)
        #expect(!theirs.offersRestore, "någon annans beslut tas inte tillbaka härifrån (papperskorgen har Återställ)")
        let unknown = ProjectTrashedNotice(projectId: "p", projectName: "Roswell", byMe: true, knownTrashed: false)
        #expect(!unknown.offersRestore, "borta utan att vi vet att det är i papperskorgen: inget att återställa")
        let browser = try await AppSource.load("App/Sources/Projects/ProjectBrowserView.swift")
        let sheet = try #require(AppSource.body(of: "struct ProjectTrashedSheet: View", in: browser))
        #expect(sheet.contains("restoreProject(") && sheet.contains("L(\"common.restore\")"), "arket har bara OK (ProjectBrowserView.swift:546)")
        #expect(sheet.contains("isWorking"), "Återställ tar inte ett andra klick")
    }

    @Test @concurrent nonisolated func enAgentmappTasInteBortUtanFråga() async throws {
        let pane = try AppSource.read("App/Sources/Settings/AgentSettingsPane.swift")
        #expect(!pane.contains("Button(L(\"common.remove\")) { folders.remove(folder) }"), "Ta bort tar mappen direkt (AgentSettingsPane.swift:40)")
        #expect(pane.contains("confirmDestructive("), "samma fråga som för en lokal nyckel, Avbryt förvald")
    }
}
