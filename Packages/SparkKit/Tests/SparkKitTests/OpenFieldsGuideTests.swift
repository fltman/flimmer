import Foundation
import Testing
@testable import SparkKit

/// The guide does not promise more than holds: it names the places that are open on purpose,
/// and the schemas are closed everywhere else.
@Suite struct OpenFieldsGuideTests {
    static let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")

    @Test func theGuideNamesEveryPlaceThatIsOpenOnPurpose() {
        #expect(!Self.guide.contains("A 2xx answer means every value you sent was used"))
        #expect(Self.guide.contains("What that does NOT promise"))
        // The server's open fields (videoproducer: `openPathsOf`; its README has the routes).
        for field in ["`data`", "`metadata`", "`screenplayJson`", "`breakdown`", "`storyClockData`", "`workflow`", "`workflowJson`",
                      "`clientTools.*.parameters`", "`toolResults.*.args`", "`voiceAssignments`", "`restoreTracks.clipTracks`"] {
            #expect(Self.guide.contains(field), "\(field)")
        }
        #expect(Self.guide.contains("`rationale` is accepted everywhere and never acted on"))
    }

    /// The only parameters of the registry whose schema is an open object or a list of anything
    /// are the ones the guide names: a new one must be named there, or closed.
    @Test func theOnlyOpenParametersAreTheOnesTheGuideNames() {
        var open: [String] = []
        for op in AgentOperations.all {
            for param in op.params {
                switch param.kind {
                case .object, .array, .steps: open.append("\(op.name).\(param.name)")
                default: break
                }
            }
        }
        #expect(open == ["batch.run.steps"], "\(open)")
        // And a batch step's own schema: `params` is an object, everything around it is closed.
        let batch = AgentOperations.all.first { $0.name == "batch.run" }
        #expect(batch != nil)
        #expect(Self.guide.contains("a step's `params` is a plain `object`"))
    }

    @Test func theAgentAPINeverDeletesAProject() {
        #expect(Self.guide.contains("The agent API never deletes a project"))
        for op in AgentOperations.all {
            let deletesProject = op.method == .DELETE && op.path.hasPrefix("/api/v1/projects")
            #expect(!deletesProject, "\(op.name)")
            #expect(!["projects.delete", "projects.trash", "projects.remove", "projects.restore"].contains(op.name), "\(op.name)")
        }
        // The rule itself: nothing in the registry removes or restores a project…
        #expect(AgentOperations.projectRemovals().map(\.name) == [])
        // …and it catches such an operation the day somebody adds one, whatever it is called.
        func planted(_ name: String, _ method: AgentOperation.Method, _ path: String) -> AgentOperation {
            AgentOperation(name, method, path, summary: "x", example: .init(path: path, response: "{}"))
        }
        let caught = [
            planted("projects.delete", .DELETE, "/api/v1/projects/{id}"), planted("projects.trash", .POST, "/api/v1/projects/{id}/trash"),
            planted("projects.restore", .POST, "/api/v1/projects/{id}/restore"), planted("project.purge", .POST, "/api/v1/project/{id}/purge"),
            planted("workspace.cleanUp", .DELETE, "/api/v1/projects/{id}"), planted("workspace.trashRestore", .POST, "/api/v1/trash/projects/{id}/restore"),
            planted("projects.archive", .POST, "/api/v1/projects/{id}/archive"),
        ]
        let allowed = [
            planted("projects.list", .GET, "/api/v1/projects"), planted("projects.open", .POST, "/api/v1/projects/{id}/open"),
            planted("trash.list", .GET, "/api/v1/trash"), planted("shots.delete", .DELETE, "/api/v1/shots/{id}"),
            planted("stories.restore", .POST, "/api/v1/stories/{id}/restore"), planted("share.revoke", .DELETE, "/api/v1/share/links/{id}"),
        ]
        #expect(AgentOperations.projectRemovals(in: caught + allowed).map(\.name) == caught.map(\.name))
        // The trash is listed, with the projects, and that is all.
        let list = AgentOperations.named("trash.list")
        #expect(list?.method == .GET && list?.summary.contains("no operation puts a project in the trash or takes one out") == true)
    }
}
