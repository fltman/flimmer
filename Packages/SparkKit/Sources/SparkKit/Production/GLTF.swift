import Foundation
import simd

// MARK: - glTF 2.0 reader

/// A glTF 2.0 model (`.glb` or `.gltf`) read into plain geometry, ready to hand to SceneKit.
///
/// Apple's frameworks don't read glTF: on macOS 27 ModelIO's `canImportFileExtension("glb")`
/// is false and SceneKit and RealityKit fail to load the file. This reader covers what
/// World Labs and other generators export: meshes with positions, normals, texture
/// coordinates and vertex colours (float or quantized), indexed or not, triangle lists,
/// strips and fans, sparse accessors, the node hierarchy, and metallic-roughness materials
/// with base colour, normal and emissive textures. Compressed geometry (Draco, meshopt) and
/// Basis textures are reported as unsupported; animation and skins are ignored (the rest pose
/// is shown).
public struct GLTFModel: Sendable {
    public struct Primitive: Sendable {
        public var positions: [SIMD3<Float>]
        public var normals: [SIMD3<Float>]
        public var texCoords: [SIMD2<Float>]
        public var colors: [SIMD4<Float>]
        /// Triangle list.
        public var indices: [UInt32]
        public var material: Int?
    }

    public struct Mesh: Sendable {
        public var primitives: [Primitive]
    }

    public enum AlphaMode: String, Sendable { case opaque = "OPAQUE", mask = "MASK", blend = "BLEND" }

    public struct Material: Sendable {
        public var baseColor = SIMD4<Float>(1, 1, 1, 1)
        public var baseColorImage: Int?
        public var metallic: Float = 1
        public var roughness: Float = 1
        /// Roughness in the green channel, metalness in the blue one (glTF's layout).
        public var metallicRoughnessImage: Int?
        public var normalImage: Int?
        public var emissive = SIMD3<Float>(0, 0, 0)
        public var emissiveImage: Int?
        public var doubleSided = false
        public var alphaMode = AlphaMode.opaque
        /// `KHR_materials_unlit`: shown with its colours as they are.
        public var unlit = false
    }

    public struct Image: Sendable {
        public var data: Data
        public var mimeType: String?
    }

    /// A mesh placed in the scene with its world transform.
    public struct Instance: Sendable {
        public var mesh: Int
        public var transform: simd_float4x4
    }

    public var meshes: [Mesh]
    public var materials: [Material]
    public var images: [Image]
    public var instances: [Instance]

    /// World-space bounding box of everything placed; nil for an empty scene.
    public var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
        var any = false
        for instance in instances where meshes.indices.contains(instance.mesh) {
            for primitive in meshes[instance.mesh].primitives {
                for p in primitive.positions {
                    let w = instance.transform * SIMD4<Float>(p, 1)
                    let v = SIMD3<Float>(w.x, w.y, w.z)
                    lo = simd_min(lo, v); hi = simd_max(hi, v)
                    any = true
                }
            }
        }
        return any ? (lo, hi) : nil
    }

    public var triangleCount: Int {
        instances.reduce(0) { sum, i in
            sum + (meshes.indices.contains(i.mesh) ? meshes[i.mesh].primitives.reduce(0) { $0 + $1.indices.count / 3 } : 0)
        }
    }
}

public extension GLTFError {
    /// The error for an agent: English, and the same whatever language the app runs in.
    var agentDescription: String {
        switch self {
        case .notGLTF: "The file is not a glTF model."
        case .unsupportedVersion(let v): "glTF \(v) is not supported, only 2.0."
        case .unsupportedExtension(let name): "The model uses \(name), which Flimmer cannot read."
        case .missingResource(let uri): "The model refers to \(uri), which could not be fetched."
        case .separateFiles(let uris): "The model refers to separate files (\(GLTFError.listed(uris))) and cannot be shown. Export it as GLB, or as glTF with embedded data."
        case .jsonTooLarge: "A .gltf file can be at most 64 MB. Export the model as GLB instead."
        case .invalid(let damage): "The model file is damaged (\(damage.agentDescription))."
        }
    }
}

public enum GLTFError: Error, LocalizedError, Equatable {
    case notGLTF
    case unsupportedVersion(String)
    case unsupportedExtension(String)
    case missingResource(String)
    /// The model keeps buffers or textures in files of their own; an upload is one file.
    case separateFiles([String])
    /// A `.gltf` (JSON) over the server's limit for one; a `.glb` may be larger.
    case jsonTooLarge
    case invalid(GLTFDamage)

    public var errorDescription: String? {
        switch self {
        case .notGLTF: L("error.gltf.notGLTF")
        case .unsupportedVersion(let v): L("error.gltf.unsupportedVersion", v)
        case .unsupportedExtension(let name): L("error.gltf.unsupportedExtension", name)
        case .missingResource(let uri): L("error.gltf.missingResource", uri)
        case .separateFiles(let uris):
            L("error.gltf.separateFiles", GLTFError.listed(uris))
        case .jsonTooLarge: L("error.gltf.jsonTooLarge")
        case .invalid(let damage): L("error.gltf.invalid", damage.title)
        }
    }
}

/// What is wrong in a damaged model file: in the app's language for the alert, in English for an agent.
public enum GLTFDamage: Equatable, Sendable {
    case truncated, noJSON, chunkOutsideFile, invalidDataURI, bufferWithoutData(Int), unknownBuffer, viewOutsideBuffer
    case unknownAccessor, invalidAccessor, unknownView, invalidSparseAccessor, unknownIndexAccessor, positionNotVec3

    public var title: String {
        switch self {
        case .truncated: L("gltf.damage.truncated")
        case .noJSON: L("gltf.damage.noJSON")
        case .chunkOutsideFile: L("gltf.damage.chunkOutsideFile")
        case .invalidDataURI: L("gltf.damage.invalidDataURI")
        case .bufferWithoutData(let i): L("gltf.damage.bufferWithoutData", Localization.number(Double(i)))
        case .unknownBuffer: L("gltf.damage.unknownBuffer")
        case .viewOutsideBuffer: L("gltf.damage.viewOutsideBuffer")
        case .unknownAccessor: L("gltf.damage.unknownAccessor")
        case .invalidAccessor: L("gltf.damage.invalidAccessor")
        case .unknownView: L("gltf.damage.unknownView")
        case .invalidSparseAccessor: L("gltf.damage.invalidSparseAccessor")
        case .unknownIndexAccessor: L("gltf.damage.unknownIndexAccessor")
        case .positionNotVec3: L("gltf.damage.positionNotVec3")
        }
    }

    /// The same for an agent: English, whatever language the app runs in.
    public var agentDescription: String {
        switch self {
        case .truncated: "the file is truncated"
        case .noJSON: "the JSON is missing"
        case .chunkOutsideFile: "a chunk lies outside the file"
        case .invalidDataURI: "an invalid data URI"
        case .bufferWithoutData(let i): "buffer \(i) has no data"
        case .unknownBuffer: "an unknown buffer"
        case .viewOutsideBuffer: "a view outside its buffer"
        case .unknownAccessor: "an unknown accessor"
        case .invalidAccessor: "an invalid accessor"
        case .unknownView: "an unknown view"
        case .invalidSparseAccessor: "an invalid sparse accessor"
        case .unknownIndexAccessor: "an unknown index accessor"
        case .positionNotVec3: "POSITION is not VEC3"
        }
    }
}

/// Which files are glTF models.
extension GLTFError {
    /// At most three names, each shortened, then "…".
    static func listed(_ uris: [String]) -> String {
        let names = uris.prefix(3).map { $0.count > 60 ? String($0.prefix(57)) + "…" : $0 }
        return names.joined(separator: ", ") + (uris.count > 3 ? ", …" : "")
    }
}

public enum GLTFFile {
    public static let extensions: Set<String> = ["glb", "gltf"]

    /// True for a path or URL ending in `.glb` or `.gltf` (a query string is ignored).
    public static func isModel(_ path: String) -> Bool {
        let bare = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        let ext = (bare as NSString).pathExtension.lowercased()
        return extensions.contains(ext)
    }

    /// The server's limit for a `.gltf` (`GLTF_JSON_MAX_BYTES`): it is JSON, read whole.
    public static let jsonLimit = 64 << 20

    /// Throws when the model file at `file` can't be shown once it is uploaded: it is not
    /// glTF 2 (`notGLTF`, `unsupportedVersion`, `invalid`), or it keeps buffers or textures in
    /// separate files (`separateFiles`). The upload is the one file under a new name on the
    /// server, so nothing beside it can follow. The server checks the same; this says it
    /// before anything is sent. Reads the JSON part only, not a `.glb`'s geometry.
    public static func checkUploadable(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 20) ?? Data()
        let json: Data
        if head.starts(with: [0x67, 0x6C, 0x54, 0x46]) {
            guard head.count == 20 else { throw GLTFError.invalid(.truncated) }
            func u32(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(head[head.startIndex + at + $1]) << (8 * $1) } }
            guard u32(4) == 2 else { throw GLTFError.unsupportedVersion("\(u32(4))") }
            guard u32(16) == 0x4E4F534A else { throw GLTFError.invalid(.noJSON) }
            json = try handle.read(upToCount: u32(12)) ?? Data()
            guard json.count == u32(12), !json.isEmpty else { throw GLTFError.invalid(.truncated) }
        } else {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= jsonLimit else { throw GLTFError.jsonTooLarge }
            json = head + (try handle.readToEnd() ?? Data())
        }
        let uris = try GLTFLoader.externalURIs(in: json)
        let version = (try? JSONDecoder().decode(JSONValue.self, from: json))?["asset"]?["version"]?.stringValue ?? ""
        guard version.hasPrefix("2") else { throw GLTFError.unsupportedVersion(version.isEmpty ? "?" : version) }
        guard uris.isEmpty else { throw GLTFError.separateFiles(uris) }
    }
}

public extension GLTFFile {
    /// The alert when model files dropped on the canvas were refused for what they hold.
    static var refusalTitle: String { L("gltf.refusalTitle") }

    /// The same for an agent (the local agent API): English, whatever language the app runs in.
    static func agentRefusalMessage(_ refused: [(name: String, error: GLTFError)]) -> String? {
        guard !refused.isEmpty else { return nil }
        return refused.map { "\($0.name): \($0.error.agentDescription)" }.joined(separator: "\n")
    }

    /// One line per refused file ("scen.gltf: Modellen hänvisar till …"); nil when there are none.
    static func refusalMessage(_ refused: [(name: String, error: GLTFError)]) -> String? {
        guard !refused.isEmpty else { return nil }
        return refused.map { "\($0.name): \($0.error.errorDescription ?? "")" }.joined(separator: "\n")
    }
}

public enum GLTFLoader {
    /// Extensions whose data this reader can't decode; a model that requires one fails clearly.
    static let unreadable: Set<String> = ["KHR_draco_mesh_compression", "EXT_meshopt_compression", "KHR_meshopt_compression",
                                         "KHR_texture_basisu", "EXT_texture_avif"]

    /// The external files (relative URIs of buffers and images) a `.gltf` needs beside it.
    /// A `.glb` normally has none.
    public static func externalURIs(in data: Data) throws -> [String] {
        let (json, _) = try split(data)
        var out: [String] = []
        for key in ["buffers", "images"] {
            for item in json[key]?.arrayValue ?? [] {
                if let uri = item["uri"]?.stringValue, !uri.hasPrefix("data:"), !out.contains(uri) { out.append(uri) }
            }
        }
        return out
    }

    /// Reads a `.glb` or `.gltf`. `resources` holds the external files by their URI as
    /// written in the model (see `externalURIs`).
    public static func load(_ data: Data, resources: [String: Data] = [:]) throws -> GLTFModel {
        let (json, bin) = try split(data)
        let version = json["asset"]?["version"]?.stringValue ?? ""
        guard version.hasPrefix("2") else { throw GLTFError.unsupportedVersion(version.isEmpty ? "?" : version) }
        for name in json["extensionsRequired"]?.arrayValue?.compactMap(\.stringValue) ?? [] where unreadable.contains(name) {
            throw GLTFError.unsupportedExtension(name)
        }
        let doc = Document(json: json, bin: bin, resources: resources)
        let buffers = try doc.buffers()
        let reader = AccessorReader(json: json, buffers: buffers)

        var meshes: [GLTFModel.Mesh] = []
        for mesh in json["meshes"]?.arrayValue ?? [] {
            var primitives: [GLTFModel.Primitive] = []
            for primitive in mesh["primitives"]?.arrayValue ?? [] {
                if let ext = primitive["extensions"]?.objectValue, let name = ext.keys.first(where: unreadable.contains) {
                    throw GLTFError.unsupportedExtension(name)
                }
                if let p = try reader.primitive(primitive) { primitives.append(p) }
            }
            meshes.append(GLTFModel.Mesh(primitives: primitives))
        }

        let images = try doc.images(buffers: buffers)
        let materials = (json["materials"]?.arrayValue ?? []).map { Self.material($0, textures: json["textures"]?.arrayValue ?? []) }
        let instances = try Self.instances(json, meshCount: meshes.count)
        return GLTFModel(meshes: meshes, materials: materials, images: images, instances: instances)
    }

    // MARK: Container

    /// The JSON part and, for a `.glb`, the binary chunk.
    static func split(_ data: Data) throws -> (JSONValue, Data?) {
        let bytes = [UInt8](data)
        if bytes.count >= 12, bytes[0] == 0x67, bytes[1] == 0x6C, bytes[2] == 0x54, bytes[3] == 0x46 {
            func u32(_ at: Int) -> Int {
                Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24
            }
            guard u32(4) == 2 else { throw GLTFError.unsupportedVersion("\(u32(4))") }
            var offset = 12
            var json: JSONValue?
            var bin: Data?
            let end = min(u32(8), bytes.count)
            while offset + 8 <= end {
                let length = u32(offset), type = u32(offset + 4)
                let start = offset + 8
                guard length >= 0, start + length <= bytes.count else { throw GLTFError.invalid(.chunkOutsideFile) }
                let chunk = data.subdata(in: data.startIndex + start ..< data.startIndex + start + length)
                if type == 0x4E4F534A, json == nil {
                    json = try JSONDecoder().decode(JSONValue.self, from: chunk)
                } else if type == 0x004E4942, bin == nil {
                    bin = chunk
                }
                offset = start + length
            }
            guard let json else { throw GLTFError.invalid(.noJSON) }
            return (json, bin)
        }
        guard let first = bytes.first(where: { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 || $0 == 0xEF || $0 == 0xBB || $0 == 0xBF) }),
              first == UInt8(ascii: "{"),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data), json["asset"] != nil
        else { throw GLTFError.notGLTF }
        return (json, nil)
    }

    private struct Document {
        let json: JSONValue
        let bin: Data?
        let resources: [String: Data]

        func resolve(_ uri: String) throws -> Data {
            if uri.hasPrefix("data:") {
                guard let comma = uri.firstIndex(of: ","), uri[..<comma].hasSuffix(";base64"),
                      let data = Data(base64Encoded: String(uri[uri.index(after: comma)...]))
                else { throw GLTFError.invalid(.invalidDataURI) }
                return data
            }
            if let data = resources[uri] ?? uri.removingPercentEncoding.flatMap({ resources[$0] }) { return data }
            throw GLTFError.missingResource(uri)
        }

        func buffers() throws -> [Data] {
            try (json["buffers"]?.arrayValue ?? []).enumerated().map { i, buffer in
                if let uri = buffer["uri"]?.stringValue { return try resolve(uri) }
                guard i == 0, let bin else { throw GLTFError.invalid(.bufferWithoutData(i)) }
                return bin
            }
        }

        func images(buffers: [Data]) throws -> [GLTFModel.Image] {
            let views = json["bufferViews"]?.arrayValue ?? []
            return (json["images"]?.arrayValue ?? []).map { image in
                let mime = image["mimeType"]?.stringValue
                if let uri = image["uri"]?.stringValue {
                    // A missing texture leaves the material plain instead of failing the model.
                    return GLTFModel.Image(data: (try? resolve(uri)) ?? Data(), mimeType: mime)
                }
                if let v = image["bufferView"]?.intValue, views.indices.contains(v),
                   let data = try? AccessorReader.slice(views[v], buffers: buffers, offset: 0, length: nil) {
                    return GLTFModel.Image(data: data, mimeType: mime)
                }
                return GLTFModel.Image(data: Data(), mimeType: mime)
            }
        }
    }

    // MARK: Materials

    static func material(_ m: JSONValue, textures: [JSONValue]) -> GLTFModel.Material {
        func image(_ ref: JSONValue?) -> Int? {
            guard let t = ref?["index"]?.intValue, textures.indices.contains(t) else { return nil }
            let texture = textures[t]
            return texture["source"]?.intValue
                ?? texture["extensions"]?["EXT_texture_webp"]?["source"]?.intValue
        }
        func floats(_ v: JSONValue?) -> [Float] { v?.arrayValue?.compactMap { $0.doubleValue.map(Float.init) } ?? [] }
        var out = GLTFModel.Material()
        let pbr = m["pbrMetallicRoughness"]
        let base = floats(pbr?["baseColorFactor"])
        if base.count == 4 { out.baseColor = SIMD4(base[0], base[1], base[2], base[3]) }
        out.baseColorImage = image(pbr?["baseColorTexture"])
        if let v = pbr?["metallicFactor"]?.doubleValue { out.metallic = Float(v) }
        if let v = pbr?["roughnessFactor"]?.doubleValue { out.roughness = Float(v) }
        out.metallicRoughnessImage = image(pbr?["metallicRoughnessTexture"])
        out.normalImage = image(m["normalTexture"])
        let emissive = floats(m["emissiveFactor"])
        if emissive.count == 3 { out.emissive = SIMD3(emissive[0], emissive[1], emissive[2]) }
        out.emissiveImage = image(m["emissiveTexture"])
        out.doubleSided = m["doubleSided"]?.boolValue ?? false
        out.alphaMode = m["alphaMode"]?.stringValue.flatMap(GLTFModel.AlphaMode.init(rawValue:)) ?? .opaque
        out.unlit = m["extensions"]?["KHR_materials_unlit"] != nil
        return out
    }

    // MARK: Scene graph

    static func instances(_ json: JSONValue, meshCount: Int) throws -> [GLTFModel.Instance] {
        let nodes = json["nodes"]?.arrayValue ?? []
        let roots: [Int]
        let scenes = json["scenes"]?.arrayValue ?? []
        if !scenes.isEmpty {
            let index = json["scene"]?.intValue ?? 0
            let scene = scenes.indices.contains(index) ? scenes[index] : scenes[0]
            roots = scene["nodes"]?.arrayValue?.compactMap(\.intValue) ?? []
        } else {
            let children = Set(nodes.flatMap { $0["children"]?.arrayValue?.compactMap(\.intValue) ?? [] })
            roots = nodes.indices.filter { !children.contains($0) }
        }
        var out: [GLTFModel.Instance] = []
        var visiting = Set<Int>()
        func visit(_ i: Int, _ parent: simd_float4x4) {
            guard nodes.indices.contains(i), !visiting.contains(i) else { return }   // a cycle is not a tree
            visiting.insert(i)
            defer { visiting.remove(i) }
            let node = nodes[i]
            let world = parent * localTransform(node)
            if let mesh = node["mesh"]?.intValue, mesh >= 0, mesh < meshCount {
                out.append(GLTFModel.Instance(mesh: mesh, transform: world))
            }
            for child in node["children"]?.arrayValue?.compactMap(\.intValue) ?? [] { visit(child, world) }
        }
        for root in roots { visit(root, matrix_identity_float4x4) }
        return out
    }

    static func localTransform(_ node: JSONValue) -> simd_float4x4 {
        let m = node["matrix"]?.arrayValue?.compactMap { $0.doubleValue.map(Float.init) } ?? []
        if m.count == 16 {
            // Column-major, like simd.
            return simd_float4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                           SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
        }
        func vec(_ key: String, _ count: Int) -> [Float]? {
            let v = node[key]?.arrayValue?.compactMap { $0.doubleValue.map(Float.init) } ?? []
            return v.count == count ? v : nil
        }
        var transform = matrix_identity_float4x4
        if let t = vec("translation", 3) { transform.columns.3 = SIMD4(t[0], t[1], t[2], 1) }
        if let r = vec("rotation", 4) {
            transform *= simd_float4x4(simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3]).normalized)
        }
        if let s = vec("scale", 3) {
            transform *= simd_float4x4(diagonal: SIMD4(s[0], s[1], s[2], 1))
        }
        return transform
    }

    // MARK: Normals

    /// Smooth vertex normals from the triangles, for primitives that come without them.
    public static func computeNormals(positions: [SIMD3<Float>], indices: [UInt32]) -> [SIMD3<Float>] {
        var normals = [SIMD3<Float>](repeating: .zero, count: positions.count)
        var i = 0
        while i + 2 < indices.count {
            let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
            i += 3
            guard a < positions.count, b < positions.count, c < positions.count else { continue }
            // Area-weighted face normal.
            let n = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
            normals[a] += n; normals[b] += n; normals[c] += n
        }
        return normals.map { simd_length($0) > 0 ? simd_normalize($0) : SIMD3(0, 1, 0) }
    }
}

// MARK: - Accessors

private struct AccessorReader {
    let json: JSONValue
    let buffers: [Data]
    var accessors: [JSONValue] { json["accessors"]?.arrayValue ?? [] }
    var views: [JSONValue] { json["bufferViews"]?.arrayValue ?? [] }

    /// Upper bound on elements read from one accessor, so a corrupt count can't exhaust memory.
    static let maxCount = 50_000_000

    static func slice(_ view: JSONValue, buffers: [Data], offset: Int, length: Int?) throws -> Data {
        guard let b = view["buffer"]?.intValue, buffers.indices.contains(b) else { throw GLTFError.invalid(.unknownBuffer) }
        let buffer = buffers[b]
        let start = (view["byteOffset"]?.intValue ?? 0) + offset
        let viewLength = view["byteLength"]?.intValue ?? 0
        let count = length ?? (viewLength - offset)
        guard start >= 0, count >= 0, start + count <= buffer.count else { throw GLTFError.invalid(.viewOutsideBuffer) }
        return buffer.subdata(in: buffer.startIndex + start ..< buffer.startIndex + start + count)
    }

    static func components(_ type: String) -> Int? {
        ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16][type]
    }

    static func size(_ componentType: Int) -> Int? {
        [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4][componentType]
    }

    /// The accessor's values as floats, `components` per element.
    func floats(_ index: Int) throws -> (values: [Float], components: Int) {
        guard accessors.indices.contains(index) else { throw GLTFError.invalid(.unknownAccessor) }
        let a = accessors[index]
        guard let type = a["type"]?.stringValue, let comps = Self.components(type),
              let componentType = a["componentType"]?.intValue, let size = Self.size(componentType),
              let count = a["count"]?.intValue, count >= 0, count <= Self.maxCount
        else { throw GLTFError.invalid(.invalidAccessor) }
        let normalized = a["normalized"]?.boolValue ?? false
        var values = [Float](repeating: 0, count: count * comps)
        if let v = a["bufferView"]?.intValue {
            guard views.indices.contains(v) else { throw GLTFError.invalid(.unknownView) }
            let view = views[v]
            let elementSize = comps * size
            let stride = max(view["byteStride"]?.intValue ?? elementSize, elementSize)
            let offset = a["byteOffset"]?.intValue ?? 0
            let needed = count == 0 ? 0 : (count - 1) * stride + elementSize
            let data = try Self.slice(view, buffers: buffers, offset: offset, length: needed)
            data.withUnsafeBytes { raw in
                for e in 0..<count {
                    for c in 0..<comps {
                        values[e * comps + c] = Self.read(raw, at: e * stride + c * size, type: componentType, normalized: normalized)
                    }
                }
            }
        }
        if let sparse = a["sparse"] {
            try applySparse(sparse, to: &values, components: comps, componentType: componentType, normalized: normalized)
        }
        return (values, comps)
    }

    private func applySparse(_ sparse: JSONValue, to values: inout [Float], components comps: Int,
                             componentType: Int, normalized: Bool) throws {
        guard let count = sparse["count"]?.intValue, count > 0,
              let idx = sparse["indices"], let iv = idx["bufferView"]?.intValue, views.indices.contains(iv),
              let it = idx["componentType"]?.intValue, let isize = Self.size(it),
              let val = sparse["values"], let vv = val["bufferView"]?.intValue, views.indices.contains(vv),
              let vsize = Self.size(componentType)
        else { throw GLTFError.invalid(.invalidSparseAccessor) }
        let idata = try Self.slice(views[iv], buffers: buffers, offset: idx["byteOffset"]?.intValue ?? 0, length: count * isize)
        let vdata = try Self.slice(views[vv], buffers: buffers, offset: val["byteOffset"]?.intValue ?? 0, length: count * comps * vsize)
        let elements = values.count / max(comps, 1)
        idata.withUnsafeBytes { iraw in
            vdata.withUnsafeBytes { vraw in
                for s in 0..<count {
                    let target = Int(Self.read(iraw, at: s * isize, type: it, normalized: false))
                    guard target >= 0, target < elements else { continue }
                    for c in 0..<comps {
                        values[target * comps + c] = Self.read(vraw, at: (s * comps + c) * vsize, type: componentType, normalized: normalized)
                    }
                }
            }
        }
    }

    static func read(_ raw: UnsafeRawBufferPointer, at offset: Int, type: Int, normalized: Bool) -> Float {
        switch type {
        case 5126: return raw.loadUnaligned(fromByteOffset: offset, as: Float32.self)
        case 5121:
            let v = Float(raw[offset]); return normalized ? v / 255 : v
        case 5120:
            let v = Float(Int8(bitPattern: raw[offset])); return normalized ? max(v / 127, -1) : v
        case 5123:
            let v = Float(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self)))
            return normalized ? v / 65535 : v
        case 5122:
            let v = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: Int16.self)))
            return normalized ? max(v / 32767, -1) : v
        case 5125:
            return Float(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
        default: return 0
        }
    }

    /// Indices read exactly (floats lose precision above 2^24).
    func indices(_ index: Int) throws -> [UInt32] {
        guard accessors.indices.contains(index) else { throw GLTFError.invalid(.unknownIndexAccessor) }
        let a = accessors[index]
        guard let componentType = a["componentType"]?.intValue, [5121, 5123, 5125].contains(componentType),
              let size = Self.size(componentType), let count = a["count"]?.intValue, count >= 0, count <= Self.maxCount,
              let v = a["bufferView"]?.intValue, views.indices.contains(v)
        else {
            // Rare forms (sparse indices) go through the float path.
            return try floats(index).values.map { UInt32(max($0, 0)) }
        }
        let view = views[v]
        let stride = max(view["byteStride"]?.intValue ?? size, size)
        let needed = count == 0 ? 0 : (count - 1) * stride + size
        let data = try Self.slice(view, buffers: buffers, offset: a["byteOffset"]?.intValue ?? 0, length: needed)
        return data.withUnsafeBytes { raw in
            (0..<count).map { e in
                let o = e * stride
                switch componentType {
                case 5121: return UInt32(raw[o])
                case 5123: return UInt32(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt16.self)))
                default: return UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))
                }
            }
        }
    }

    func primitive(_ p: JSONValue) throws -> GLTFModel.Primitive? {
        let mode = p["mode"]?.intValue ?? 4
        guard [4, 5, 6].contains(mode), let attributes = p["attributes"], let position = attributes["POSITION"]?.intValue else {
            return nil   // points and lines are not drawn
        }
        let (pos, pc) = try floats(position)
        guard pc == 3 else { throw GLTFError.invalid(.positionNotVec3) }
        let positions = stride(from: 0, to: pos.count, by: 3).map { SIMD3(pos[$0], pos[$0 + 1], pos[$0 + 2]) }

        var raw: [UInt32]
        if let i = p["indices"]?.intValue {
            raw = try indices(i)
        } else {
            raw = (0..<UInt32(positions.count)).map { $0 }
        }
        var triangles: [UInt32]
        switch mode {
        case 5:
            var t: [UInt32] = []
            if raw.count >= 3 {
                for k in 0..<(raw.count - 2) {
                    t += k % 2 == 0 ? [raw[k], raw[k + 1], raw[k + 2]] : [raw[k + 1], raw[k], raw[k + 2]]
                }
            }
            triangles = t
        case 6:
            var t: [UInt32] = []
            if raw.count >= 3 { for k in 1..<(raw.count - 1) { t += [raw[0], raw[k], raw[k + 1]] } }
            triangles = t
        default:
            triangles = Array(raw.prefix(raw.count - raw.count % 3))
        }
        // A corrupt index would read past the vertices: such triangles are dropped.
        let limit = UInt32(positions.count)
        if triangles.contains(where: { $0 >= limit }) {
            var kept: [UInt32] = []
            kept.reserveCapacity(triangles.count)
            for t in stride(from: 0, to: triangles.count, by: 3)
            where triangles[t] < limit && triangles[t + 1] < limit && triangles[t + 2] < limit {
                kept += [triangles[t], triangles[t + 1], triangles[t + 2]]
            }
            triangles = kept
        }

        var normals: [SIMD3<Float>] = []
        if let n = attributes["NORMAL"]?.intValue, let (vals, c) = try? floats(n), c == 3, vals.count == positions.count * 3 {
            normals = stride(from: 0, to: vals.count, by: 3).map { SIMD3(vals[$0], vals[$0 + 1], vals[$0 + 2]) }
        } else {
            normals = GLTFLoader.computeNormals(positions: positions, indices: triangles)
        }
        var uvs: [SIMD2<Float>] = []
        if let t = attributes["TEXCOORD_0"]?.intValue, let (vals, c) = try? floats(t), c == 2, vals.count == positions.count * 2 {
            uvs = stride(from: 0, to: vals.count, by: 2).map { SIMD2(vals[$0], vals[$0 + 1]) }
        }
        var colors: [SIMD4<Float>] = []
        if let k = attributes["COLOR_0"]?.intValue, let (vals, c) = try? floats(k), c == 3 || c == 4, vals.count == positions.count * c {
            colors = stride(from: 0, to: vals.count, by: c).map { SIMD4(vals[$0], vals[$0 + 1], vals[$0 + 2], c == 4 ? vals[$0 + 3] : 1) }
        }
        return GLTFModel.Primitive(positions: positions, normals: normals, texCoords: uvs, colors: colors,
                                   indices: triangles, material: p["material"]?.intValue)
    }
}

private extension JSONValue {
    var arrayValue: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
    var objectValue: [String: JSONValue]? { if case .object(let o) = self { o } else { nil } }
    var intValue: Int? { doubleValue.flatMap { $0.isFinite && $0.rounded() == $0 && abs($0) < 1e12 ? Int($0) : nil } }
}

// MARK: - Fetching a model

public extension GLTFLoader {
    /// Downloads and reads the model at `url`, fetching the external buffers and textures a
    /// `.gltf` refers to from beside it. Only relative references on the same server are
    /// followed; anything else counts as missing.
    static func load(from url: URL, session: URLSession = SecretSession.media) async throws -> GLTFModel {
        func fetch(_ remote: URL) async throws -> Data {
            let (data, response) = try await session.data(from: remote)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            guard (200..<300).contains(status) else {
                throw APIError.server(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
            }
            return data
        }
        let data = try await fetch(url)
        var resources: [String: Data] = [:]
        for uri in try externalURIs(in: data) {
            guard !uri.contains("://"), !uri.hasPrefix("//"),
                  let remote = URL(string: uri, relativeTo: url)?.absoluteURL, remote.host() == url.host() else { continue }
            if let file = try? await fetch(remote) { resources[uri] = file }
        }
        let resolved = resources
        return try await Task.detached(priority: .userInitiated) { try load(data, resources: resolved) }.value
    }
}

// MARK: - On the canvas

public extension CanvasNode {
    /// A glTF model on the canvas: an `image` node with the model's URL (like the web, which
    /// keeps videos as image nodes too), square, centred on `center`. The card shows a
    /// rendered still and the lightbox turns the model in 3D.
    static func model3D(url: String, name: String, centredAt center: CGPoint, side: Double = 300) -> CanvasNode {
        CanvasNode(id: "model3d-\(UUID().uuidString.lowercased())", type: .image,
                   x: center.x - side / 2, y: center.y - side / 2, width: side, height: side,
                   data: ["url": .string(url), "filename": .string(name), "model3d": true])
    }

    /// Whether the node shows a glTF model.
    var isModel3D: Bool { url.map(GLTFFile.isModel) ?? false }
}
