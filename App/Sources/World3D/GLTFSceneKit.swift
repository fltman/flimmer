import SwiftUI
import SceneKit
import ImageIO
import Metal
import SparkKit

/// Turns a `GLTFModel` (read by SparkKit, since Apple's frameworks don't read glTF) into a
/// SceneKit scene with a framing camera and soft studio lighting.
///
/// Not tied to the main actor: canvas thumbnails are built and rendered offscreen in the
/// background, each with its own scene, so a large model never stalls the board.
nonisolated enum GLTFSceneBuilder {
    /// Name of the camera node that frames the model.
    static let cameraName = "gltf.camera"

    static func scene(from model: GLTFModel) -> SCNScene {
        let scene = SCNScene()
        let images = model.images.map { decode($0.data) }
        let materials = model.materials.map { material($0, images: images) }
        let geometries = model.meshes.map { mesh in mesh.primitives.map { geometry($0, materials: materials) } }
        for instance in model.instances where geometries.indices.contains(instance.mesh) {
            let node = SCNNode()
            node.simdTransform = instance.transform
            for geometry in geometries[instance.mesh] { node.addChildNode(SCNNode(geometry: geometry)) }
            scene.rootNode.addChildNode(node)
        }
        // Image-based light so metallic-roughness materials aren't black, plus a key light.
        scene.lightingEnvironment.contents = NSColor(white: 0.75, alpha: 1)
        scene.lightingEnvironment.intensity = 1.2
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 900
        key.eulerAngles = SCNVector3(-0.8, 0.6, 0)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 250
        scene.rootNode.addChildNode(fill)
        scene.rootNode.addChildNode(camera(for: model.bounds))
        return scene
    }

    /// A camera three-quarters in front of the model, far enough to see all of it.
    static func camera(for bounds: (min: SIMD3<Float>, max: SIMD3<Float>)?) -> SCNNode {
        let lo = bounds?.min ?? SIMD3(-1, -1, -1), hi = bounds?.max ?? SIMD3(1, 1, 1)
        let center = (lo + hi) / 2
        let radius = max(simd_length(hi - lo) / 2, 0.001)
        let camera = SCNCamera()
        camera.fieldOfView = 40
        let distance = radius / sin(Float(camera.fieldOfView) * .pi / 360) * 1.05
        camera.zNear = Double(max(distance - radius * 2, distance / 1000))
        camera.zFar = Double(distance + radius * 4)
        let node = SCNNode()
        node.name = cameraName
        node.camera = camera
        node.simdPosition = center + simd_normalize(SIMD3<Float>(0.55, 0.4, 1)) * distance
        node.simdLook(at: center)
        return node
    }

    static func target(of scene: SCNScene) -> SCNVector3 {
        let (lo, hi) = scene.rootNode.boundingBox
        return SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
    }

    // MARK: Geometry and materials

    private static func geometry(_ p: GLTFModel.Primitive, materials: [SCNMaterial]) -> SCNGeometry {
        var sources = [source(p.positions, semantic: .vertex, components: 3),
                       source(p.normals, semantic: .normal, components: 3)]
        if p.texCoords.count == p.positions.count { sources.append(source(p.texCoords, semantic: .texcoord, components: 2)) }
        if p.colors.count == p.positions.count { sources.append(source(p.colors, semantic: .color, components: 4)) }
        let indexData = p.indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let element = SCNGeometryElement(data: indexData, primitiveType: .triangles, primitiveCount: p.indices.count / 3,
                                         bytesPerIndex: MemoryLayout<UInt32>.size)
        let geometry = SCNGeometry(sources: sources, elements: [element])
        if let m = p.material, materials.indices.contains(m) {
            geometry.materials = [materials[m]]
        } else {
            let plain = SCNMaterial()
            plain.lightingModel = .physicallyBased
            plain.diffuse.contents = NSColor(white: 0.8, alpha: 1)
            plain.metalness.contents = 0.0
            plain.roughness.contents = 0.8
            geometry.materials = [plain]
        }
        return geometry
    }

    /// A geometry source over an array of SIMD vectors (their stride includes padding).
    private static func source<V>(_ values: [V], semantic: SCNGeometrySource.Semantic, components: Int) -> SCNGeometrySource {
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: semantic, vectorCount: values.count, usesFloatComponents: true,
                                 componentsPerVector: components, bytesPerComponent: MemoryLayout<Float>.size,
                                 dataOffset: 0, dataStride: MemoryLayout<V>.stride)
    }

    private static func material(_ m: GLTFModel.Material, images: [CGImage?]) -> SCNMaterial {
        func image(_ index: Int?) -> CGImage? { index.flatMap { images.indices.contains($0) ? images[$0] : nil } }
        let out = SCNMaterial()
        out.lightingModel = m.unlit ? .constant : .physicallyBased
        // glTF factors are linear.
        let linear = NSColorSpace(cgColorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!)!
        var c = [CGFloat(m.baseColor.x), CGFloat(m.baseColor.y), CGFloat(m.baseColor.z), CGFloat(m.baseColor.w)]
        let base = NSColor(colorSpace: linear, components: &c, count: 4)
        if let texture = image(m.baseColorImage) {
            out.diffuse.contents = texture
            if m.baseColor != SIMD4(1, 1, 1, 1) { out.multiply.contents = base }
        } else {
            out.diffuse.contents = base
        }
        if let packed = image(m.metallicRoughnessImage),
           let metal = channel(of: packed, 2), let rough = channel(of: packed, 1) {
            // SceneKit reads one channel per property; glTF packs both into one texture.
            out.metalness.contents = metal
            out.metalness.intensity = CGFloat(m.metallic)
            out.roughness.contents = rough
            out.roughness.intensity = CGFloat(m.roughness)
        } else {
            out.metalness.contents = NSNumber(value: m.metallic)
            out.roughness.contents = NSNumber(value: m.roughness)
        }
        if let normal = image(m.normalImage) { out.normal.contents = normal }
        if let emissive = image(m.emissiveImage) {
            out.emission.contents = emissive
        } else if m.emissive != .zero {
            var e = [CGFloat(m.emissive.x), CGFloat(m.emissive.y), CGFloat(m.emissive.z), 1]
            out.emission.contents = NSColor(colorSpace: linear, components: &e, count: 4)
        }
        out.isDoubleSided = m.doubleSided
        if m.alphaMode != .opaque || m.baseColor.w < 1 {
            out.blendMode = .alpha
            out.transparencyMode = .aOne
        }
        return out
    }

    /// One colour channel (0 red, 1 green, 2 blue) of `image` as a greyscale image.
    static func channel(of image: CGImage, _ index: Int) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let rgb = CGColorSpace(name: CGColorSpace.sRGB), let gray = CGColorSpace(name: CGColorSpace.linearGray)
        else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var out = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) { out[i] = pixels[i * 4 + index] }
        guard let provider = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: gray,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func decode(_ data: Data) -> CGImage? {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Textures above 4096 px are scaled down: the GPU budget is better spent elsewhere.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: false,
                                        kCGImageSourceThumbnailMaxPixelSize: 4096]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: Thumbnails

    /// A still of the model from its framing camera on a transparent background.
    static func snapshot(_ model: GLTFModel, maxPixel: CGFloat) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let scene = scene(from: model)
        scene.background.contents = NSColor.clear
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = scene.rootNode.childNode(withName: cameraName, recursively: false)
        let side = min(max(maxPixel, 128), 1024)
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

/// Canvas card thumbnails for glTF models, through `ImagePipeline`.
enum Model3DThumbnail {
    nonisolated static func render(_ url: URL, maxPixel: CGFloat, session: URLSession) async -> CGImage? {
        guard let model = try? await GLTFLoader.load(from: url, session: session), model.triangleCount > 0 else { return nil }
        // Off the main thread; the scene and renderer belong to this call alone.
        return await Task.detached(priority: .utility) { GLTFSceneBuilder.snapshot(model, maxPixel: maxPixel) }.value
    }
}

// MARK: - Interactive viewer

/// An orbit viewer for a glTF model: drag to turn it, pinch or scroll to zoom, ⌥-drag to pan.
struct GLTFModelViewer: View {
    let url: URL
    @State private var scene: SCNScene?
    @State private var error: String?
    @State private var triangles = 0

    var body: some View {
        ZStack {
            if let scene {
                GLTFSceneView(scene: scene)
                    .accessibilityLabel(L("gltfView.spoken", count: triangles))
                    .accessibilityIdentifier("model3d.view")
            } else if let error {
                ContentUnavailableView(L("gltfView.unavailable"), systemImage: "cube.transparent", description: Text(error))
            } else {
                ProgressView(L("gltfView.loading"))
            }
        }
        .overlay(alignment: .bottom) {
            if scene != nil {
                Text(L("gltfView.hint"))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.regularMaterial, in: .capsule)
                    .padding(8)
                    .accessibilityHidden(true)
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        scene = nil
        error = nil
        do {
            let model = try await GLTFLoader.load(from: url)
            guard model.triangleCount > 0 else { error = L("gltfView.noSurface"); return }
            triangles = model.triangleCount
            scene = GLTFSceneBuilder.scene(from: model)
        } catch is CancellationError {
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }
}

/// SceneKit view with turntable orbit around the model.
struct GLTFSceneView: NSViewRepresentable {
    let scene: SCNScene
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> SCNView {
        let view = OrbitSceneView()
        view.scene = scene
        view.pointOfView = scene.rootNode.childNode(withName: GLTFSceneBuilder.cameraName, recursively: false)
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = GLTFSceneBuilder.target(of: scene)
        view.defaultCameraController.inertiaEnabled = true
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = background
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        if view.scene !== scene {
            view.scene = scene
            view.pointOfView = scene.rootNode.childNode(withName: GLTFSceneBuilder.cameraName, recursively: false)
            view.defaultCameraController.target = GLTFSceneBuilder.target(of: scene)
        }
        view.backgroundColor = background
    }

    /// The viewer's surround (`Color.viewerBackground`): black when dark, light grey when light.
    private var background: NSColor { colorScheme == .dark ? .black : NSColor(white: 0.9, alpha: 1) }
}

/// SceneKit's own camera control pans on a scroll (wheel or two-finger), so the scroll wheel
/// could not zoom as the viewer promises. Here a scroll moves the camera toward (deltaY > 0,
/// as ⌘-scroll zooms in on the canvas) or away from the point under the pointer, as a pinch
/// does; drag turns and ⌥-drag pans.
final class OrbitSceneView: SCNView {
    override func scrollWheel(with event: NSEvent) {
        guard allowsCameraControl, event.scrollingDeltaY != 0 else { super.scrollWheel(with: event); return }
        let amount = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.1
        // dolly's positive direction is away from the point.
        defaultCameraController.dolly(by: -Float(amount), onScreenPoint: convert(event.locationInWindow, from: nil),
                                      viewport: bounds.size)
    }
}
