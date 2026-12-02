import SwiftUI
import SceneKit
import UniformTypeIdentifiers
import SparkKit

/// SceneKit view of a point cloud with orbit/fly camera control.
/// Holds the live SCNView so SwiftUI buttons can snapshot it (a binding set from
/// makeNSView is not reliable inside sheets).
@MainActor
final class SCNViewHolder {
    weak var view: SCNView?
}

struct PointCloudView: NSViewRepresentable {
    let cloud: PointCloud
    let holder: SCNViewHolder
    /// A scene loaded from a model file (USDZ, OBJ…), shown instead of the point cloud.
    var fileScene: SCNScene?

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .black
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.antialiasingMode = .multisampling4X
        if let fileScene {
            view.scene = fileScene
            // Models usually come without lights or a camera of their own.
            view.autoenablesDefaultLighting = true
        } else {
            view.scene = Self.scene(for: cloud)
        }
        holder.view = view
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {}

    static func scene(for cloud: PointCloud) -> SCNScene {
        let scene = SCNScene()
        let count = cloud.pointCount
        var vertices = [SCNVector3](); vertices.reserveCapacity(count)
        var colors = [SIMD4<Float>](); colors.reserveCapacity(count)
        for i in 0..<count {
            vertices.append(SCNVector3(CGFloat(cloud.positions[i * 3]), CGFloat(cloud.positions[i * 3 + 1]), CGFloat(cloud.positions[i * 3 + 2])))
            let c = i * 3 + 2 < cloud.colors.count
                ? SIMD4(cloud.colors[i * 3], cloud.colors[i * 3 + 1], cloud.colors[i * 3 + 2], 1)
                : SIMD4<Float>(0.7, 0.7, 0.7, 1)
            colors.append(c)
        }
        let vertexSource = SCNGeometrySource(vertices: vertices)
        let colorData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
        let colorSource = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: count, usesFloatComponents: true,
                                            componentsPerVector: 4, bytesPerComponent: MemoryLayout<Float>.size,
                                            dataOffset: 0, dataStride: MemoryLayout<SIMD4<Float>>.stride)
        let indices = (0..<Int32(count)).map { $0 }
        let element = SCNGeometryElement(indices: indices, primitiveType: .point)
        element.pointSize = 3
        element.minimumPointScreenSpaceRadius = 1.5
        element.maximumPointScreenSpaceRadius = 6
        let geometry = SCNGeometry(sources: [vertexSource, colorSource], elements: [element])
        geometry.firstMaterial?.lightingModel = .constant
        scene.rootNode.addChildNode(SCNNode(geometry: geometry))

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zFar = Double(cloud.extent) * 20
        camera.camera?.focalLength = 35
        let c = cloud.center
        camera.position = SCNVector3(CGFloat(c.x), CGFloat(c.y), CGFloat(c.z) + CGFloat(cloud.extent) * 1.4)
        camera.look(at: SCNVector3(CGFloat(c.x), CGFloat(c.y), CGFloat(c.z)))
        scene.rootNode.addChildNode(camera)
        return scene
    }
}

/// Viewer sheet: explore the world and capture the current view as a canvas image.
struct World3DViewer: View {
    let title: String
    let cloud: PointCloud
    var session: ProjectSession?
    /// Set for a model loaded from its file instead of a point cloud.
    var fileScene: SCNScene? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var holder = SCNViewHolder()
    @State private var focal: Double = 35
    @State private var status: String?

    var body: some View {
        VStack(spacing: 0) {
            PointCloudView(cloud: cloud, holder: holder, fileScene: fileScene)
                .accessibilityLabel(L("world3D.viewer.spoken", title))
            Divider()
            HStack(spacing: 14) {
                if let status { Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Text(L("promptOptions.focalLength")).foregroundStyle(.secondary)
                // action: sheets.3dBrannviddIVisningen
                Slider(value: $focal, in: 14...135).frame(width: 140)
                    .accessibilityLabel(L("promptOptions.focalLength"))
                    .accessibilityValue(L("promptOptions.focalLength.spoken", count: Int(focal)))
                    .onChange(of: focal) { _, f in holder.view?.pointOfView?.camera?.focalLength = f }
                Text(verbatim: "\(Int(focal)) mm").monospacedDigit().frame(width: 52, alignment: .leading)
                if let session, session.canEdit {
                    // action: sheets.3dFangaBildTillCanvasen
                    Button(L("world3D.capture"), systemImage: "camera.aperture") { capture(session) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .help(L("world3D.capture.help"))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .toolSheet(title, subtitle: fileScene == nil ? L("world3D.points", count: cloud.pointCount) : L("world3D.model"), size: .large)
    }

    private func capture(_ session: ProjectSession) {
        guard let view = holder.view else { status = L("world3D.capture.noView"); return }
        let image = view.snapshot()
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            status = L("world3D.capture.failed")
            return
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("3d-capture-\(UUID().uuidString.prefix(8)).png")
        do { try png.write(to: file) } catch { status = UserFacingError.message(for: error); return }
        status = L("world3D.capture.uploading")
        let pov = view.pointOfView
        let meta: [String: JSONValue] = [
            "focalLength": .number(focal),
            "cameraPosition": .array([pov?.position.x, pov?.position.y, pov?.position.z].map { .number(Double($0 ?? 0)) }),
            "source": "world3d",
        ]
        session.uploadFiles([file], at: session.canvas.visibleCenter, extraData: meta) { ok in
            // The picture is on the server, or the upload failed: either way the file is done with.
            try? FileManager.default.removeItem(at: file)
            status = ok ? L("world3D.capture.placed") : L("world3D.capture.uploadFailed")
        }
    }
}

/// Workspace 3D library: uploaded scans/models and their point clouds.
struct World3DLibrary: View {
    let workspaceId: String
    var session: ProjectSession?
    @Environment(AppSession.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var models: [World3DModel] = []
    @State private var error: String?
    @State private var opened: OpenedWorld?
    @State private var importing = false
    @State private var busy = false

    struct OpenedWorld: Identifiable {
        let id = UUID(); let title: String; let cloud: PointCloud
        var fileScene: SCNScene? = nil
        /// The downloaded model file the scene reads from, removed when the viewer closes.
        var temporaryFile: URL? = nil
    }
    /// The file of the model that is open (see `OpenedWorld.temporaryFile`).
    @State private var openedFile: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("world3D.library.formats"))
                .font(.caption).foregroundStyle(.secondary)
            // action: sheets.3dListaModeller
            List(models) { m in
                let viewing = World3DViewing.of(format: m.format, hasSceneData: m.hasSceneData)
                HStack {
                    Image(systemName: m.hasSceneData == true ? "circle.hexagongrid" : "cube.transparent")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(m.hasSceneData == true ? L("world3D.kind.pointCloud") : L("world3D.kind.noPreview"))
                    VStack(alignment: .leading) {
                        Text(m.originalName)
                        Text(verbatim: ([m.format.uppercased(), ByteCountFormatter.string(fromByteCount: Int64(m.fileSize), countStyle: .file)]
                                       + [m.pointCount.map { L("world3D.points", count: $0) }].compactMap { $0 }).joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(m.createdAt, format: .dateTime.day().month().year().locale(Localization.locale)).font(.caption).foregroundStyle(.secondary)
                    if viewing == .gltf, let session, session.canEdit {
                        // action: sheets.3dLaggGltfPaCanvasen
                        Button(L("searchSheet.place")) {
                            session.canvas.add(.model3D(url: m.url, name: m.originalName, centredAt: session.canvas.visibleCenter))
                            dismiss()
                        }
                        .accessibilityLabel(L("world3D.place.spoken", m.originalName))
                        .accessibilityIdentifier("world3d.place.\(m.id)")
                        .help(L("world3D.place.help"))
                    }
                    // action: sheets.3dOppnaOchVisa
                    Button(L("common.open")) { open(m) }.disabled(viewing == .unsupported || busy)
                        .accessibilityLabel(L("world3D.open.spoken", m.originalName))
                        .help(viewing == .pointCloud ? L("world3D.open.help.pointCloud") : viewing == .unsupported ? L("world3D.open.help.unsupported") : L("world3D.open.help.model"))
                }
            }
            .overlay {
                if models.isEmpty {
                    ContentUnavailableView(L("world3D.library.empty"), systemImage: "cube",
                                           description: Text(L("world3D.library.empty.text")))
                }
            }
            if let error { StatusLabel(.error, error) }
        }
        .padding(16)
        .toolSheet(L("world3D.library.title"), size: .medium) {
            if busy { ProgressView().controlSize(.small) }
            // action: sheets.3dLaddaUpp
            Button(L("world3D.upload"), systemImage: "square.and.arrow.up") { importing = true }
                .disabled(busy)
        }
        .task { await load() }
        .fileImporter(isPresented: $importing, allowedContentTypes: ["ply", "usdz", "obj", "glb", "gltf", "splat"]
            .compactMap { UTType(filenameExtension: $0) }) { result in
            if case .success(let url) = result { upload(url) }
        }
        .appSheet(item: $opened, onDismiss: {
            // SceneKit may read textures from the file while the viewer is open; not after.
            if let file = openedFile { try? FileManager.default.removeItem(at: file) }
            openedFile = nil
        }) { World3DViewer(title: $0.title, cloud: $0.cloud, session: session, fileScene: $0.fileScene) }
    }

    /// Placeholder for viewers that show a model file instead of a point cloud.
    static let emptyCloud = PointCloud(positions: [], colors: [])

    private func load() async {
        do { models = try await app.api.world3dModels(workspaceId: workspaceId) } catch { self.error = UserFacingError.message(for: error) }
    }

    private func open(_ m: World3DModel) {
        busy = true
        Task {
            defer { busy = false }
            if World3DViewing.of(format: m.format, hasSceneData: m.hasSceneData) == .gltf {
                do {
                    guard let remote = app.api.resolveMediaURL(m.url) else { throw APIError.transport(L("world3D.error.badAddress")) }
                    let model = try await GLTFLoader.load(from: remote)
                    opened = OpenedWorld(title: m.originalName, cloud: Self.emptyCloud, fileScene: GLTFSceneBuilder.scene(from: model))
                } catch { self.error = L("world3D.error.open", UserFacingError.message(for: error)) }
                return
            }
            if World3DViewing.of(format: m.format, hasSceneData: m.hasSceneData) == .sceneFile {
                do {
                    let file = try await app.api.downloadWorld3DFile(m)
                    // Kept while the viewer is open (SceneKit may read textures lazily) and
                    // removed when it closes; removed at once if the file cannot be opened.
                    let scene: SCNScene
                    do { scene = try SCNScene(url: file, options: [.checkConsistency: true]) } catch {
                        try? FileManager.default.removeItem(at: file)
                        throw error
                    }
                    openedFile = file
                    opened = OpenedWorld(title: m.originalName, cloud: Self.emptyCloud, fileScene: scene, temporaryFile: file)
                } catch { self.error = L("world3D.error.open", UserFacingError.message(for: error)) }
                return
            }
            do {
                let detail = try await app.api.world3dModel(m.id)
                if let cloud = detail.sceneData { opened = OpenedWorld(title: m.originalName, cloud: cloud) }
            } catch { self.error = UserFacingError.message(for: error) }
        }
    }

    private func upload(_ url: URL) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let model = try await app.api.uploadWorld3D(url, workspaceId: workspaceId)
                await load()
                if let cloud = model.sceneData { opened = OpenedWorld(title: model.originalName, cloud: cloud) }
            } catch { self.error = UserFacingError.message(for: error) }
        }
    }
}
