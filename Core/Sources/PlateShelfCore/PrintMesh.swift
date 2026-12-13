import Foundation
import ZIPFoundation
import simd

public struct PrintMesh: Sendable {
    public var name: String
    public var vertices: [SIMD3<Float>]
    public var indices: [UInt32]
    public init(name: String, vertices: [SIMD3<Float>], indices: [UInt32]) {
        self.name = name
        self.vertices = vertices
        self.indices = indices
    }
    public var bounds: (min: SIMD3<Float>, max: SIMD3<Float>) {
        var low = vertices.first ?? .zero, high = low
        for point in vertices { low = simd_min(low, point); high = simd_max(high, point) }
        return (low, high)
    }
    public static func read(_ url: URL) throws -> [Self] {
        let reader = try ThreeMFReader(url: url)
        var documents = [String: MeshParser](), result = [Self]()
        var bytes = 128 * 1024 * 1024, budget = 1_500_000, visits = 10_000
        func document(_ path: String) throws -> MeshParser {
            if let cached = documents[path] { return cached }
            guard let data = try reader.read(path, limit: bytes), data.range(of: Data("<!DOCTYPE".utf8)) == nil,
                  !data.prefix(256).contains(0) else { throw CocoaError(.fileReadCorruptFile) }
            bytes -= data.count
            let delegate = MeshParser(path)
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            parser.delegate = delegate
            guard parser.parse() else { throw CocoaError(.fileReadCorruptFile) }
            documents[path] = delegate
            return delegate
        }
        func walk(_ ref: MeshReference, _ parent: simd_float4x4, _ depth: Int) throws {
            visits -= 1
            guard depth < 32, visits > 0, result.count < 1024 else { throw LibraryError.limitExceeded("3MF") }
            let doc = try document(ref.path)
            guard var part = doc.meshes[ref.id] else { throw CocoaError(.fileReadCorruptFile) }
            let matrix = parent * ref.matrix
            if !part.indices.isEmpty {
                budget -= max(part.vertices.count, part.indices.count / 3)
                guard budget >= 0, part.indices.allSatisfy({ Int($0) < part.vertices.count }) else { throw LibraryError.limitExceeded("3MF") }
                part.vertices = try part.vertices.map {
                    let p = matrix * SIMD4<Float>($0, 1)
                    let v = SIMD3<Float>(p.x, p.y, p.z) * doc.scale
                    guard simd_length(v) < 1_000_000 else { throw CocoaError(.fileReadCorruptFile) }
                    return v
                }
                result.append(part)
            }
            for child in doc.links[ref.id] ?? [] { try walk(child, matrix, depth + 1) }
        }
        let root = try document("3d/3dmodel.model")
        for item in root.build { try walk(item, matrix_identity_float4x4, 0) }
        guard !result.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }
}

private struct MeshReference {
    let path: String
    let id: String
    var matrix = matrix_identity_float4x4
}

private final class MeshParser: NSObject, XMLParserDelegate {
    let path: String
    var scale: Float = 1
    var meshes = [String: PrintMesh]()
    var build = [MeshReference]()
    var links = [String: [MeshReference]]()
    var id = ""
    init(_ path: String) { self.path = path }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        switch name.split(separator: ":").last {
        case "model":
            scale = ["inch":25.4, "micron":0.001, "foot":304.8, "meter":1000, "centimeter":10][a["unit"] ?? ""] ?? 1
        case "object":
            guard let key = a["id"], meshes[key] == nil, meshes.count < 10000 else { parser.abortParsing(); return }
            id = key
            meshes[id] = PrintMesh(name: a["name"] ?? "#\(key)", vertices: [], indices: [])
        case "vertex":
            guard let x = Float(a["x"] ?? ""), let y = Float(a["y"] ?? ""), let z = Float(a["z"] ?? "") else { parser.abortParsing(); return }
            meshes[id]?.vertices.append([x,y,z])
        case "triangle":
            guard let x = UInt32(a["v1"] ?? ""), let y = UInt32(a["v2"] ?? ""), let z = UInt32(a["v3"] ?? "") else { parser.abortParsing(); return }
            meshes[id]?.indices.append(contentsOf: [x,y,z])
        case "item", "component":
            guard let key = a["objectid"] else { parser.abortParsing(); return }
            let reference = a.first { $0.key.hasSuffix(":path") }?.value ?? path
            var ref = MeshReference(path: reference.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased(), id: key)
            if let raw = a["transform"] {
                let numbers = raw.split(whereSeparator: \.isWhitespace).compactMap { Float($0) }
                guard numbers.count == 12 else { parser.abortParsing(); return }
                for i in 0..<12 { ref.matrix[i/3][i%3] = numbers[i] }
            }
            if name.hasSuffix("item") { build.append(ref) } else { links[id, default: []].append(ref) }
        default: break
        }
    }
}
