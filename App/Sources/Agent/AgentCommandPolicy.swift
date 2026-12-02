import Foundation
import SparkKit

/// Which commands of the registry (SparkKit `CommandRegistry`; the menus and ⌘K are
/// built from the same list) the local agent API offers to `commands.run`, and why the others
/// are left out: a thin reader of each command's `agent`. A command is decided in the registry,
/// with one of the rule's reasons ("Agenten når allt som fönstret gör"):
/// a new command does not reach agents until someone writes there what an agent has for it.
///
/// An offered command that changes the project's data by itself (`newStickyNote` and `newShot`)
/// is also named in SparkKit's `AgentOperation.changingCommands`, so that a sibling app's
/// request for it is shown ("Requested by …").
enum AgentCommandPolicy {
    enum Access: Equatable {
        case allowed
        /// Not offered to agents; the reason is shown in `GET /api/v1/commands`.
        case excluded(String)
    }

    /// Where a command runs: in the open project, in the project browser (workspace level), or
    /// with no window at all (the Help menu's manual).
    enum Scope { case project, workspace, app }

    static func access(_ command: WorkflowCommand) -> Access {
        switch command.spec.agent {
        case .command: .allowed
        case .operation(let operation): .excluded("operation: an agent does it with \(operation)")
        case .none(let why): .excluded(why.apiText)
        }
    }

    static func scope(_ command: WorkflowCommand) -> Scope {
        switch command.spec.scope {
        case .project: .project
        case .workspace: .workspace
        case .app: .app
        }
    }

    /// Offered to agents, in the registry's order.
    static var allowed: [WorkflowCommand] { CommandRegistry.all.filter { $0.agent == .command }.map(\.id) }

    /// `reasonCode` and the operation that does it (or will), for a command that is not offered.
    static func excludedFields(_ command: WorkflowCommand) -> [String: JSONValue] {
        switch command.spec.agent {
        case .command: return [:]
        case .operation(let operation):
            return ["reasonCode": .string("operation"), "operation": .string(operation)]
        case .none(let why):
            var fields: [String: JSONValue] = ["reasonCode": .string(why.code)]
            if case .pending(let operation) = why { fields["pendingOperation"] = .string(operation) }
            else if let operation = why.operation { fields["operation"] = .string(operation) }
            return fields
        }
    }
}
