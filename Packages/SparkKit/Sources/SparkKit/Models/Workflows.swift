import Foundation

/// One-click multi-step generations (server `/api/workflows/execute`).
public enum WorkflowType: String, Codable, Sendable, CaseIterable, Identifiable {
    case sceneCoverage = "scene_coverage"
    case characterAction = "character_action"
    case dialogueCoverage = "dialogue_coverage"
    case timeJump = "time_jump"
    case sceneJump = "scene_jump"
    case storyBeats = "story_beats"
    case brollCoverage = "broll_coverage"
    case characterCreation = "character_creation"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sceneCoverage: L("workflow.sceneCoverage")
        case .characterAction: L("workflow.characterAction")
        case .dialogueCoverage: L("workflow.dialogueCoverage")
        case .timeJump: L("workflow.timeJump")
        case .sceneJump: L("workflow.sceneJump")
        case .storyBeats: L("workflow.storyBeats")
        case .brollCoverage: L("workflow.brollCoverage")
        case .characterCreation: L("workflow.characterCreation")
        }
    }

    public var icon: String {
        switch self {
        case .sceneCoverage: "camera"
        case .characterAction: "figure.walk"
        case .dialogueCoverage: "bubble.left.and.bubble.right"
        case .timeJump: "clock"
        case .sceneJump: "mappin.and.ellipse"
        case .storyBeats: "book"
        case .brollCoverage: "film"
        case .characterCreation: "person.crop.rectangle.stack"
        }
    }
}

public struct WorkflowRequest: Encodable, Sendable {
    public var type: WorkflowType
    public var sourcePrompt: String?
    public var sourceImageUrl: String?
    public var sourceNodeId: String?
    public var model: String?
    public var workspaceId: String
    public var projectId: String?

    public init(type: WorkflowType, sourcePrompt: String?, sourceImageUrl: String?, sourceNodeId: String?,
                model: String?, workspaceId: String, projectId: String?) {
        self.type = type
        self.sourcePrompt = sourcePrompt
        self.sourceImageUrl = sourceImageUrl
        self.sourceNodeId = sourceNodeId
        self.model = model
        self.workspaceId = workspaceId
        self.projectId = projectId
    }
}

public struct WorkflowStarted: Decodable, Sendable {
    public var workflowId: String
    public var groupLabel: String?
    public var totalSteps: Int?
}

public struct UpscaleStarted: Decodable, Sendable {
    public var jobId: String
}

public extension APIClient {
    func runWorkflow(_ request: WorkflowRequest) async throws -> WorkflowStarted {
        try await post("/api/workflows/execute", request)
    }

    /// `imageUrl` must be absolute (the server validates it as a URL).
    /// `nodeId` is stored with the job so it can be re-attached to its canvas node later.
    func upscale(imageUrl: String, scale: Int, workspaceId: String, projectId: String?, nodeId: String? = nil) async throws -> UpscaleStarted {
        struct Body: Encodable { let imageUrl: String; let scale: Int; let workspaceId: String; let projectId: String?; let nodeId: String? }
        return try await post("/api/ai/upscale", Body(imageUrl: imageUrl, scale: scale, workspaceId: workspaceId,
                                                      projectId: projectId, nodeId: nodeId))
    }
}
