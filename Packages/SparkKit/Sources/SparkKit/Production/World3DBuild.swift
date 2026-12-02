import Foundation
import Observation

/// A 3D world being built on the server (a picture → a point cloud), as the project window
/// follows it: its progress, its job and the canvas node it is built from (that node's menu and
/// the window's bar offer to stop it), and its cancel. In SparkKit now, so that a
/// test shows that the cancel reaches the server; it was ProjectSession's.
@MainActor
@Observable
public final class World3DBuild {
    /// 0–100 while it is being built; nil otherwise.
    public private(set) var progress: Int?
    /// The job at the server and the node it is built from, once the server has answered.
    public private(set) var job: (id: String, nodeId: String)?

    public init() {}

    /// Builds a world from `imageURL` (absolute). `opened` gets the point cloud, `failed` the
    /// reason it could not be made; a cancel (here, or by the same user elsewhere) says nothing.
    @discardableResult
    public func start(api: APIClient, imageURL: String, workspaceId: String, projectId: String?, nodeId: String,
                      opened: @escaping @MainActor (PointCloud) -> Void,
                      failed: @escaping @MainActor (Error) -> Void) -> Task<Void, Never> {
        progress = 0
        return Task {
            defer { progress = nil; job = nil }
            do {
                let id = try await api.generateWorld3D(imageURL: imageURL, workspaceId: workspaceId, projectId: projectId)
                job = (id, nodeId)
                let cloud = try await api.waitForWorld3D(id) { p in await MainActor.run { self.progress = p } }
                opened(cloud)
            } catch is World3DCanceled {
                // Cancelled: nothing was made, nothing to say.
            } catch {
                failed(error)
            }
        }
    }

    /// Stops the world being built (`DELETE /api/jobs/:id`). It is built on the server, so
    /// nothing was sent to an AI service and nothing was charged. The DELETE is sent from a task
    /// of its own (the Stop rule): the caller's task may be cancelled, and a request from a
    /// cancelled task never arrives. Nil when it was sent (or nothing was being built); else why not.
    @discardableResult
    public func cancel(api: APIClient) async -> Error? {
        guard let job else { return nil }
        let id = job.id
        return await Task { () -> Error? in
            do { _ = try await api.cancelJob(id); return nil } catch { return error }
        }.value
    }
}
