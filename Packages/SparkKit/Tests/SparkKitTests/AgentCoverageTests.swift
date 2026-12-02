import Foundation
import Testing
@testable import SparkKit

/// An agent has the same command of Flimmer as a person ("Agenten når allt som fönstret
/// gör"): every command of the registry and every window action of
/// `WindowAction` has an operation, commands.run, or one of the rule's reasons; the operations
/// still missing are `knownGaps`, keyed on the operation, and the list only shrinks.
@Suite struct AgentCoverageTests {
    static let operations = Set(AgentOperations.all.map(\.name))
    /// Every id with its way: the commands' and the window actions'.
    static var everything: [(id: String, agent: CommandSpec.Agent, changesExisting: Bool)] {
        CommandRegistry.all.map { ($0.id.rawValue, $0.agent, false) } + WindowAction.all.map { ($0.id, $0.agent, $0.changesExisting) }
    }
    /// The operations still missing, with every id they will close.
    static var knownGaps: [String: Set<String>] {
        CommandRegistry.knownGaps.merging(WindowAction.knownGaps) { $0.union($1) }
    }
    /// Measured when the registry was done (584: 38 commands and 546 window actions), and again when
    /// measured again when every control was linked of the views to its row (588: 38 commands and 550 window
    /// actions; the four controls the report had not counted are in its commit). Each block that
    /// closes a gap lowers it in the same commit: it only goes down from here. 584
    /// (41 commands and 543 window actions). The seven controls that are registry commands now
    /// (the script tools' buttons, Ny shot in three views, the trash, the storyboard's PDF and
    /// Skapa shots av markerade) name the command, not a row: -7; Ny scen…, Ny story… and the
    /// storyboard's PDF are commands with their missing operation: +3; Ny shot and the trash are
    /// commands.run (Ny shot as Ny lapp is, the trash as the sheets).
    static let ceiling = 582

    // 1: no id without a way, and every id once.
    @Test func everyIdHasAWayAndIsListedOnce() {
        let ids = Self.everything.map(\.id)
        #expect(Set(ids).count == ids.count, "an id twice: \(Dictionary(grouping: ids) { $0 }.filter { $1.count > 1 }.keys.sorted())")
        #expect(WindowAction.all.count >= 600, "the report's rows are all there")
        for action in WindowAction.all { #expect(!action.place.isEmpty, "\(action.id) says where it is") }
    }

    // 2: the ways name real operations; a paid reason's operation is paid and takes allowPaid.
    @Test func theWaysNameRealOperations() {
        for (id, agent, _) in Self.everything {
            switch agent {
            case .operation(let op): #expect(Self.operations.contains(op), "\(id): \(op) is not an operation")
            case .none(.paid(let op?)):
                let operation = AgentOperations.named(op)
                #expect(operation?.paid == true && operation?.param("allowPaid") != nil, "\(id): \(op) is not a paid operation with allowPaid")
            case .none(.clipboard(let op)), .none(.otherAppWindow(let op)):
                #expect(Self.operations.contains(op), "\(id): \(op) is not an operation")
            default: break
            }
        }
    }

    // 3: a gap whose operation exists now must leave the list (it shrinks by itself).
    @Test func aGapWhoseOperationExistsLeavesTheList() {
        for op in Self.knownGaps.keys { #expect(!Self.operations.contains(op), "\(op) exists now: move \(Self.knownGaps[op]?.sorted() ?? []) to .operation") }
    }

    // 4: changing what exists needs more than an add.
    @Test func changingWhatExistsIsNotAnAdd() {
        for (id, agent, changes) in Self.everything where changes {
            if case .operation(let op) = agent { #expect(!op.hasSuffix(".add") && !op.hasSuffix(".create") && !op.hasSuffix(".addNote"), "\(id): \(op)") }
        }
    }

    // 5: the ceiling, which only goes down.
    @Test func theGapsOnlyShrink() {
        let count = Set(Self.knownGaps.values.flatMap { $0 }).count
        #expect(count <= Self.ceiling, "knownGaps has \(count) ids, the ceiling is \(Self.ceiling)")
        #expect(count >= Self.ceiling, "the ceiling is \(Self.ceiling) but only \(count) are left: lower it in this commit")
    }

    // 7: block export's buttons (the close and quit questions' Exportera ändringarna…, B3's way
    // back) are listed with one of the rule's reasons, never as a gap: the ceiling is not raised.
    @Test func blockExportsButtonsHaveTheRulesReason() throws {
        let expected: [String: CommandSpec.Agent] = ["sheets.stangfraganExporteraAndringarna": .none(.panelFiles),
                                                     "sheets.avslutsfraganExporteraAndringarna": .none(.panelFiles),
                                                     "sheets.projektlistanBytTillbaka": .none(.system)]
        for (id, agent) in expected { #expect(WindowAction.all.first { $0.id == id }?.agent == agent, "\(id)") }
        // The buttons are where the rows say.
        #expect(try AppSource.read("App/Sources/Projects/ProjectScreen.swift").contains("Button(ProjectCloseGuard.exportTitle)"))
        #expect(try AppSource.read("App/Sources/Support/QuitController.swift").contains("if let export { alert.addButton(withTitle: export) }"))
        #expect(try AppSource.read("App/Sources/Projects/CanvasJournalViews.swift").contains("Button(notice.switchBackTitle, action: switchBack)"))
    }

    // 6: no reasons outside the rule.
    @Test func onlyTheRulesReasons() {
        #expect(Exemption.ruleCodes == ["paid", "audience", "pointer", "clipboard", "view", "keys", "panel_files", "other_app_window",
                                        "system", "consent_safety", "discards_changes", "pending"])
        for (id, agent, _) in Self.everything {
            if case .none(let why) = agent { #expect(Exemption.ruleCodes.contains(why.code), "\(id)") }
        }
    }
}
