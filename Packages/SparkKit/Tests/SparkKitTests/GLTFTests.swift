import Testing
import Foundation
import simd
@testable import SparkKit

/// Builds small glTF files by hand.
private enum Fixture {
    static func bytes<T>(_ values: [T]) -> Data { values.withUnsafeBufferPointer { Data(buffer: $0) } }

    static func padded(_ data: Data, with byte: UInt8 = 0) -> Data {
        var d = data
        while d.count % 4 != 0 { d.append(byte) }
        return d
    }

    static func glb(json: [String: Any], bin: Data) throws -> Data {
        let j = padded(try JSONSerialization.data(withJSONObject: json), with: 0x20)
        let b = padded(bin)
        var out = Data()
        func u32(_ v: Int) { out.append(contentsOf: withUnsafeBytes(of: UInt32(v).littleEndian, Array.init)) }
        out.append(contentsOf: [0x67, 0x6C, 0x54, 0x46]); u32(2); u32(12 + 8 + j.count + 8 + b.count)
        u32(j.count); u32(0x4E4F534A); out.append(j)
        u32(b.count); u32(0x004E4942); out.append(b)
        return out
    }

    /// One triangle (indices as UInt16), no normals, red material, under a translated parent.
    static func triangle() throws -> Data {
        let positions = bytes([Float(0), 0, 0, 1, 0, 0, 0, 1, 0])
        let indices = padded(bytes([UInt16(0), 1, 2]))
        let json: [String: Any] = [
            "asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": [0]]],
            "nodes": [["translation": [10, 0, 0], "children": [1]], ["mesh": 0, "scale": [2, 2, 2]]],
            "meshes": [["primitives": [["attributes": ["POSITION": 0], "indices": 1, "material": 0]]]],
            "materials": [["pbrMetallicRoughness": ["baseColorFactor": [1, 0, 0, 1], "metallicFactor": 0, "roughnessFactor": 0.5],
                           "doubleSided": true, "alphaMode": "BLEND"]],
            "buffers": [["byteLength": positions.count + indices.count]],
            "bufferViews": [["buffer": 0, "byteOffset": 0, "byteLength": positions.count],
                            ["buffer": 0, "byteOffset": positions.count, "byteLength": 6]],
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"],
                          ["bufferView": 1, "componentType": 5123, "count": 3, "type": "SCALAR"]],
        ]
        return try glb(json: json, bin: positions + indices)
    }
}

@Suite struct GLTFTests {
    @Test func readsABinaryGLBWithItsHierarchyAndMaterial() throws {
        let model = try GLTFLoader.load(try Fixture.triangle())
        #expect(model.meshes.count == 1 && model.instances.count == 1)
        let p = try #require(model.meshes.first?.primitives.first)
        #expect(p.positions == [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)])
        #expect(p.indices == [0, 1, 2])
        #expect(p.normals.allSatisfy { simd_distance($0, SIMD3(0, 0, 1)) < 1e-5 }, "normals are computed when missing")
        #expect(p.material == 0 && model.triangleCount == 1)
        let m = try #require(model.materials.first)
        #expect(m.baseColor == SIMD4(1, 0, 0, 1) && m.metallic == 0 && m.roughness == 0.5 && m.doubleSided && m.alphaMode == .blend)
        // Parent translation 10 on x, child scale 2.
        let bounds = try #require(model.bounds)
        #expect(bounds.min == SIMD3(10, 0, 0) && bounds.max == SIMD3(12, 2, 0))
    }

    @Test func readsAJSONModelWithEmbeddedAndExternalBuffers() throws {
        let positions = Fixture.bytes([Float(0), 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0])
        // Normalized UInt8 texture coordinates.
        let uvs = Fixture.bytes([UInt8(0), 0, 255, 0, 255, 255, 0, 255])
        let json: [String: Any] = [
            "asset": ["version": "2.0"],
            "nodes": [["mesh": 0, "rotation": [0, 0.7071068, 0, 0.7071068]]],
            "meshes": [["primitives": [["attributes": ["POSITION": 0, "TEXCOORD_0": 1], "mode": 6]]]],
            "buffers": [["byteLength": positions.count, "uri": "data:application/octet-stream;base64," + positions.base64EncodedString()],
                        ["byteLength": uvs.count, "uri": "uv%20s.bin"]],
            "bufferViews": [["buffer": 0, "byteLength": positions.count], ["buffer": 1, "byteLength": uvs.count]],
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3"],
                          ["bufferView": 1, "componentType": 5121, "normalized": true, "count": 4, "type": "VEC2"]],
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(try GLTFLoader.externalURIs(in: data) == ["uv%20s.bin"])
        #expect(throws: GLTFError.missingResource("uv%20s.bin")) { try GLTFLoader.load(data) }
        let model = try GLTFLoader.load(data, resources: ["uv s.bin": uvs])
        let p = try #require(model.meshes.first?.primitives.first)
        #expect(p.indices == [0, 1, 2, 0, 2, 3], "a fan becomes a triangle list")
        #expect(p.texCoords == [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
        // No scenes: the root node is used; a quarter turn about y moves +x to -z.
        let bounds = try #require(model.bounds)
        #expect(abs(bounds.min.z + 1) < 1e-4 && abs(bounds.max.x) < 1e-4)
    }

    @Test func stripsAndSparseAccessorsAreRead() throws {
        let positions = Fixture.bytes([Float(0), 0, 0, 1, 0, 0, 0, 1, 0, 1, 1, 0])
        let sparseIndex = Fixture.padded(Fixture.bytes([UInt16(3)]))
        let sparseValue = Fixture.bytes([Float(5), 5, 0])
        let json: [String: Any] = [
            "asset": ["version": "2.0"], "scenes": [["nodes": [0]]], "nodes": [["mesh": 0]],
            "meshes": [["primitives": [["attributes": ["POSITION": 0], "mode": 5]]]],
            "buffers": [["byteLength": positions.count + sparseIndex.count + sparseValue.count]],
            "bufferViews": [["buffer": 0, "byteLength": positions.count],
                            ["buffer": 0, "byteOffset": positions.count, "byteLength": 2],
                            ["buffer": 0, "byteOffset": positions.count + sparseIndex.count, "byteLength": sparseValue.count]],
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3",
                           "sparse": ["count": 1, "indices": ["bufferView": 1, "componentType": 5123],
                                      "values": ["bufferView": 2]]]],
        ]
        let model = try GLTFLoader.load(try Fixture.glb(json: json, bin: positions + sparseIndex + sparseValue))
        let p = try #require(model.meshes.first?.primitives.first)
        #expect(p.indices == [0, 1, 2, 2, 1, 3], "every other strip triangle is flipped to keep the winding")
        #expect(p.positions[3] == SIMD3(5, 5, 0), "the sparse value replaces element 3")
    }

    @Test func corruptOrUnsupportedFilesFailClearly() throws {
        #expect(throws: GLTFError.notGLTF) { try GLTFLoader.load(Data("PNG not a model".utf8)) }
        let draco: [String: Any] = ["asset": ["version": "2.0"], "extensionsRequired": ["KHR_draco_mesh_compression"]]
        #expect(throws: GLTFError.unsupportedExtension("KHR_draco_mesh_compression")) {
            try GLTFLoader.load(try JSONSerialization.data(withJSONObject: draco))
        }
        let old: [String: Any] = ["asset": ["version": "1.0"]]
        #expect(throws: GLTFError.unsupportedVersion("1.0")) { try GLTFLoader.load(try JSONSerialization.data(withJSONObject: old)) }
        // A view that runs past the end of its buffer.
        var broken = try Fixture.triangle()
        broken.removeLast(8)
        #expect(throws: GLTFError.self) { try GLTFLoader.load(broken) }
        // Out-of-range indices drop their triangle instead of reading outside the vertices.
        let positions = Fixture.bytes([Float(0), 0, 0, 1, 0, 0, 0, 1, 0])
        let indices = Fixture.padded(Fixture.bytes([UInt16(0), 1, 2, 0, 1, 9]))
        let json: [String: Any] = [
            "asset": ["version": "2.0"], "nodes": [["mesh": 0]],
            "meshes": [["primitives": [["attributes": ["POSITION": 0], "indices": 1]]]],
            "buffers": [["byteLength": positions.count + indices.count]],
            "bufferViews": [["buffer": 0, "byteLength": positions.count],
                            ["buffer": 0, "byteOffset": positions.count, "byteLength": 12]],
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"],
                          ["bufferView": 1, "componentType": 5123, "count": 6, "type": "SCALAR"]],
        ]
        let model = try GLTFLoader.load(try Fixture.glb(json: json, bin: positions + indices))
        #expect(model.meshes[0].primitives[0].indices == [0, 1, 2])
    }

    @Test func modelFilesAreRecognisedByExtension() {
        #expect(GLTFFile.isModel("/uploads/3d-models/a.glb"))
        #expect(GLTFFile.isModel("https://x/world.GLTF?token=1"))
        #expect(!GLTFFile.isModel("/uploads/a.png") && !GLTFFile.isModel("/uploads/scan.ply"))
    }

    @Test func glTFIsViewableInTheWorldLibrary() {
        #expect(World3DViewing.of(format: "glb", hasSceneData: nil) == .gltf)
        #expect(World3DViewing.of(format: ".gltf", hasSceneData: false) == .gltf)
        #expect(World3DViewing.of(format: "splat", hasSceneData: nil) == .unsupported)
    }
}

@Suite struct GLTFDownloadTests {
    @Test func fetchesTheModelAndItsRelativeFilesFromTheSameServer() async throws {
        // Values whose bytes are all ASCII, since the stub serves text.
        let positions = Fixture.bytes([Float(0), 0, 0, 2, 0, 0, 0, 2, 0])
        let json: [String: Any] = [
            "asset": ["version": "2.0"], "nodes": [["mesh": 0]],
            "meshes": [["primitives": [["attributes": ["POSITION": 0]]]]],
            "buffers": [["byteLength": positions.count, "uri": "parts/geo.bin"]],
            "images": [["uri": "http://elsewhere/tex.png"]],
            "bufferViews": [["buffer": 0, "byteLength": positions.count]],
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"]],
        ]
        let gltf = String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self)
        let binary = String(decoding: positions, as: UTF8.self)
        let seen = GLTFSeen()
        StubProtocol.setHandler({ r in
            seen.add(r.url!.absoluteString)
            switch r.url!.path {
            case "/uploads/3d-models/m.gltf": return (200, gltf)
            case "/uploads/3d-models/parts/geo.bin": return (200, binary)
            default: return (404, "")
            }
        }, host: "gltf-download")
        let model = try await GLTFLoader.load(from: URL(string: "http://gltf-download/uploads/3d-models/m.gltf")!, session: StubProtocol.session)
        #expect(model.triangleCount == 1)
        #expect(model.bounds?.max == SIMD3(2, 2, 0))
        #expect(seen.all == ["http://gltf-download/uploads/3d-models/m.gltf", "http://gltf-download/uploads/3d-models/parts/geo.bin"],
                "the texture on another server is never fetched")
        #expect(model.images.first?.data.isEmpty == true)
    }
}

private final class GLTFSeen: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ value: String) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values } }
}

@Suite struct Model3DNodeTests {
    @Test func aModelLandsAsASquareImageNodeWithItsName() {
        let node = CanvasNode.model3D(url: "/uploads/3d-models/m.glb", name: "Marble.glb", centredAt: CGPoint(x: 100, y: 50))
        #expect(node.type == .image && node.width == 300 && node.height == 300)
        #expect(node.x == -50 && node.y == -100)
        #expect(node.url == "/uploads/3d-models/m.glb" && node.data["filename"] == "Marble.glb")
        #expect(node.isModel3D && !CanvasNode(type: .image, x: 0, y: 0, width: 1, height: 1, data: ["url": "/a.png"]).isModel3D)
    }
}

/// Real model files as an exporter writes them (Fixtures/models, from make_models.py there):
/// a textured cube with its PNG in the binary chunk, a mesh with two materials, and a .gltf
/// with its buffer and texture embedded as base64 data URIs.
@Suite struct GLTFModelFileTests {
    static func file(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/models/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    static let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    @Test func aTexturedCubeGLBHasItsTextureNormalsAndUVs() throws {
        let model = try GLTFLoader.load(try Self.file("rutig-kub.glb"))
        #expect(model.triangleCount == 12 && model.instances.count == 1)
        let p = try #require(model.meshes.first?.primitives.first)
        #expect(p.positions.count == 24 && p.texCoords.count == 24 && p.normals.count == 24)
        #expect(p.normals.contains(SIMD3(0, 0, 1)) && p.normals.contains(SIMD3(-1, 0, 0)), "the file's own face normals")
        #expect(p.texCoords.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        let material = try #require(model.materials.first)
        #expect(material.baseColorImage == 0 && material.metallic == 0 && abs(material.roughness - 0.6) < 1e-6)
        let image = try #require(model.images.first)
        #expect(image.mimeType == "image/png" && image.data.prefix(8) == Self.pngSignature && image.data.count > 60)
        // Turned a little: the unit cube's corners reach past ±0.5, and no further than √3/2.
        let bounds = try #require(model.bounds)
        #expect(bounds.max.x > 0.55 && bounds.max.max() < 0.87 && bounds.min.min() > -0.87)
    }

    @Test func aMeshWithTwoMaterialsKeepsAPrimitivePerMaterial() throws {
        let model = try GLTFLoader.load(try Self.file("piedestal.glb"))
        let primitives = try #require(model.meshes.first?.primitives)
        #expect(primitives.count == 2 && primitives.map(\.material) == [0, 1])
        #expect(model.materials.count == 2)
        #expect(model.materials[0].baseColor.x < 0.6 && model.materials[1].baseColor.x > 0.7 && model.materials[1].baseColor.y < 0.2)
        #expect(model.materials[1].roughness < model.materials[0].roughness)
        #expect(model.triangleCount == 12 + 4)
        // The child node's translation (0.1 up) under a parent without one.
        let bounds = try #require(model.bounds)
        #expect(abs(bounds.min.y + 0.3) < 1e-5 && abs(bounds.max.y - 1.0) < 1e-5)
        #expect(model.images.isEmpty)
    }

    @Test func aGLTFWithEmbeddedBase64NeedsNoOtherFile() throws {
        let data = try Self.file("rutig-kub-inbaddad.gltf")
        #expect(try GLTFLoader.externalURIs(in: data).isEmpty, "data URIs are not files to fetch")
        let model = try GLTFLoader.load(data)
        #expect(model.triangleCount == 12)
        let image = try #require(model.images.first)
        #expect(image.data.prefix(8) == Self.pngSignature, "the texture comes from its data URI")
        #expect(model.materials.first?.baseColorImage == 0)
        // Same geometry as the binary file.
        let glb = try GLTFLoader.load(try Self.file("rutig-kub.glb"))
        #expect(model.meshes[0].primitives[0].positions == glb.meshes[0].primitives[0].positions)
        #expect(model.images[0].data == glb.images[0].data)
    }
}
