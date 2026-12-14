import Foundation
import Euclid
import PlateShelfCore
import simd

struct SurfacePoint: Codable, Equatable {
    var part: Int // one-based throughout the model-facing contract
    var point: SIMD3<Float>
    var normal: SIMD3<Float>
    var label: String {
        String(format: "#%d   X %.2f   Y %.2f   Z %.2f mm",part,point.x,point.y,point.z)
    }
}

struct FusionStep: Codable, Equatable {
    typealias V = SIMD3<Float>
    enum Action: String, Codable { case cut, join, intersect, transform, twist, taper, bend }
    enum Tool: String, Codable { case box, cylinder, sphere, profile, copy }
    var action: Action
    var part: Int
    var tool: Tool?
    var center: V?
    var size: V?
    var rotation: V?
    var offset: V?
    var scale: V?
    var lower: V?
    var upper: V?
    var falloff: Float?
    var outline: [SIMD2<Float>]?
    var topScale: Float?
    var axis: Int?
    var degrees: Float?
    var copyPart: Int?

    var boolean: Bool { [.cut,.join,.intersect].contains(action) }
    func valid(parts: Set<Int>) -> Bool {
        guard parts.contains(part),
              [center,size,rotation,offset,scale,lower,upper].compactMap({ $0 }).allSatisfy({ simd_length($0) < 1_000_000 }),
              [falloff,topScale,degrees].compactMap({$0}).allSatisfy(\.isFinite),
              (0...1000).contains(falloff ?? 0), (0.001...100).contains(topScale ?? 1),
              (0...2).contains(axis ?? 2), abs(degrees ?? 0) <= 720,
              simd_length(rotation ?? .zero) <= 1250 else { return false }
        if let scale, !(scale.min() >= 0.001 && scale.max() <= 100) { return false }
        if let outline {
            guard tool == .profile, (3...128).contains(outline.count),
                  outline.allSatisfy({ simd_length($0) <= 10000 }) else { return false }
        }
        if boolean {
            guard let tool, center != nil, lower == nil, upper == nil, offset == nil,
                  falloff == nil, axis == nil, degrees == nil else { return false }
            if tool == .copy { return parts.contains(copyPart ?? 0) && size == nil && topScale == nil }
            guard let size, size.min() >= 0.01, size.max() <= 10000, scale == nil, copyPart == nil else { return false }
            return (tool == .profile) == (outline != nil) && (topScale == nil || tool != .sphere)
        }
        guard tool == nil, size == nil, copyPart == nil, (lower == nil) == (upper == nil) else { return false }
        if let lower, let upper, (upper-lower).min() <= 0 { return false }
        switch action {
        case .transform: return degrees == nil && topScale == nil && (rotation != nil || scale != nil || offset != nil)
        case .twist,.bend: return degrees != nil && degrees != 0 && rotation == nil && offset == nil && scale == nil && topScale == nil
        case .taper: return topScale != nil && rotation == nil && offset == nil && scale == nil && degrees == nil
        default: return false
        }
    }
    var summary: String {
        func xyz(_ v: V) -> String { String(format:"%.2f, %.2f, %.2f", v.x,v.y,v.z) }
        var fields = ["#\(part)", L("cad." + action.rawValue)]
        if let tool { fields.append(L("cad." + tool.rawValue)) }
        if let size { fields.append(meshDimensions(size)) }
        if let center { fields.append("@ (" + xyz(center) + ")") }
        if let lower, let upper { fields.append("(\(xyz(lower))) … (\(xyz(upper)))") }
        if let offset { fields.append("Δ (\(xyz(offset))) mm") }
        if let rotation { fields.append("↻ (\(xyz(rotation)))°") }
        if let scale { fields.append("× (\(xyz(scale)))") }
        if let degrees { fields.append("\(degrees)°") }
        if let topScale { fields.append("× \(topScale)") }
        if let axis { fields.append(["X","Y","Z"].indices.contains(axis) ? ["X","Y","Z"][axis] : "?") }
        if let falloff { fields.append("± \(falloff) mm") }
        if let copyPart { fields.append("#\(copyPart)") }
        return fields.joined(separator:"  ")
    }
}

struct FusionPlan: Codable, Equatable {
    var steps: [FusionStep]
    func valid(_ ids: Set<Int>) -> Bool {
        (1...32).contains(steps.count) && steps.allSatisfy { $0.valid(parts: ids) }
    }
    var targets: Set<Int> { Set(steps.map(\.part)) }
}

struct MeshSectionRequest: Codable {
    let part: Int
    let axis: Int
    let at: Float
}

struct GeometryBrief: Encodable {
    struct Part: Encodable {
        var id: Int
        var name: String
        var low, high: SIMD3<Float>
        var triangles: Int
    }
    struct Section: Encodable {
        var plane: MeshSectionRequest
        var segments: [[SIMD2<Float>]]
        var total: Int
    }
    var bodies: [Part]
    var focus: Int?
    var pick: SurfacePoint?
    var sections: [Section] = []
    var ids: Set<Int> { Set(bodies.map(\.id)) }

    init(_ parts: [PrintMesh], selected: Int?, pick: SurfacePoint?) {
        self.pick = pick
        focus = selected.map { $0+1 }
        var indices = Array(parts.indices.prefix(64))
        if let selected, parts.indices.contains(selected), !indices.contains(selected) { indices.append(selected) }
        bodies = indices.map { i in
            let p = parts[i], b = p.bounds
            return Part(id: i+1, name: String(p.name.prefix(70)), low: b.min, high: b.max, triangles: p.indices.count/3)
        }
        if let i = selected ?? (parts.count == 1 ? 0 : nil), parts.indices.contains(i), let body = bodies.first(where: { $0.id == i+1 }) {
            for axis in 0...2 {
                let q = (body.low[axis]+body.high[axis])/2
                let at = pick?.point[axis] ?? q
                let t = min(body.high[axis]-0.002,max(body.low[axis]+0.002,at+0.001))
                if let sample = try? Self.section(.init(part:i+1,axis:axis,at:t), in:parts, limit:36) {
                    sections.append(sample)
                }
            }
        }
    }

    static func section(_ req: MeshSectionRequest, in parts: [PrintMesh], limit: Int = 100) throws -> Section {
        let k = req.axis
        guard (0...2).contains(k), req.part > 0, req.part <= parts.count, req.at.isFinite, limit > 0 else {
            throw ShelfError.message(L("cad.invalid"))
        }
        let p = parts[req.part-1], axes = [0,1,2].filter { $0 != k }
        var lines = [[SIMD2<Float>]]()
        var total = 0
        for f in stride(from:0,to:p.indices.count,by:3) {
            var a = p.vertices[Int(p.indices[f+2])]
            var start: SIMD2<Float>?
            for j in 0..<3 {
                let b = p.vertices[Int(p.indices[f+j])]
                if (a[k] < req.at) != (b[k] < req.at) {
                    let point = a + (b-a) * ((req.at-a[k])/(b[k]-a[k]))
                    let xy = SIMD2(point[axes[0]],point[axes[1]])
                    let rounded = (xy * Float(1000)).rounded(.toNearestOrAwayFromZero) / Float(1000)
                    if let start, start != rounded {
                        total += 1
                        // Deterministic reservoir for dense meshes, including later shells.
                        if total <= limit { lines.append([start,rounded]) }
                        else {
                            let slot = Int((UInt64(total) &* 11400714819323198485) >> 32) % total
                            if slot < limit { lines[slot] = [start,rounded] }
                        }
                    } else { start = rounded }
                }
                a = b
            }
        }
        return Section(plane:req,segments:lines,total:total)
    }
}

extension FusionWorkshop {
    struct Body: Codable {
        var id: Int
        var vertices: [SIMD3<Float>]
        var indices: [UInt32]
    }
    private struct Input: Encodable { let bodies: [Body]; let steps: [FusionStep] }

    static func edit(_ parts: [PrintMesh], plan: FusionPlan, endpoint: URL) async throws -> [PrintMesh] {
        guard plan.valid(Set(parts.indices.map { $0+1 })) else { throw ShelfError.message(L("cad.invalid")) }
        let error = ShelfError.message(L("cad.invalid"))
        var result = parts
        func body(_ id: Int) -> Body {
            let part = result[id - 1]
            return Body(id: id, vertices: part.vertices, indices: part.indices)
        }
        for step in plan.steps {
            try Task.checkCancellation()
            let source = body(step.part)
            var input = [source]
            if let copy = step.copyPart, copy != step.part { input.append(body(copy)) }
            let response = try await exchange(input, steps: [step], endpoint: endpoint)
            guard response.count == 1, let tool = response.first, tool.id == step.part else { throw error }
            let output = step.boolean ? try combine(source, tool, action: step.action) : tool
            if !step.boolean { try verify(vertices: output.vertices, indices: output.indices) }
            result[step.part - 1].vertices = output.vertices
            result[step.part - 1].indices = output.indices
        }
        guard result.reduce(0,{ $0 + max($1.vertices.count,$1.indices.count/3) }) <= 1_500_000 else {
            throw CocoaError(.fileReadTooLarge)
        }
        let bodies = try await exchange(plan.targets.sorted().map(body), steps: [], endpoint: endpoint)
        guard bodies.count == plan.targets.count, Set(bodies.map(\.id)) == plan.targets else { throw error }
        for output in bodies {
            let i = output.id - 1
            try verify(vertices: output.vertices, indices: output.indices)
            guard output.indices == result[i].indices,
                  output.vertices.count == result[i].vertices.count,
                  zip(output.vertices, result[i].vertices).allSatisfy({ simd_distance($0, $1) < 0.002 }),
                  output.indices != parts[i].indices || output.vertices != parts[i].vertices else { throw error }
            result[i].vertices = output.vertices
        }
        return result
    }

    static func combine(_ source: Body, _ tool: Body, action: FusionStep.Action) throws -> Body {
        try verify(vertices: source.vertices, indices: source.indices)
        try verify(vertices: tool.vertices, indices: tool.indices)
        do {
            return try boolean(source, tool, action: action, mergeFaces: false)
        } catch is ShelfError {
            // A cap fan can leave sliver triangles along a curved cut. Retry
            // with coplanar faces merged, keeping the same validation criteria.
            try Task.checkCancellation()
            return try boolean(source, tool, action: action, mergeFaces: true)
        }
    }

    private static func boolean(_ source: Body, _ tool: Body, action: FusionStep.Action, mergeFaces: Bool) throws -> Body {
        let error = ShelfError.message(L("cad.invalid"))
        func solid(_ input: Body) throws -> Mesh {
            // Suppress trigonometric noise at axis-aligned edges before splitting faces.
            func snap(_ value: Float) -> Double { (Double(value) * 100_000).rounded() / 100_000 }
            let points = input.vertices.map { Vector(snap($0.x), snap($0.y), snap($0.z)) }
            var polygons: [Polygon] = []
            for i in stride(from: 0, to: input.indices.count, by: 3) {
                let vertices = (i..<(i+3)).map { points[Int(input.indices[$0])] }
                guard let face = Polygon(vertices) else { throw error }
                polygons.append(face)
            }
            let mesh = mergeFaces ? Mesh(polygons).detessellate(isCancelled: { Task.isCancelled }) : Mesh(polygons)
            return mesh.signedVolume < 0 ? mesh.inverted() : mesh
        }
        let a = try solid(source), b = try solid(tool)
        let cancelled: @Sendable () -> Bool = { Task.isCancelled }
        let output: Mesh
        switch action {
        case .join: output = a.union(b, isCancelled: cancelled)
        case .cut: output = a.subtracting(b, isCancelled: cancelled)
        case .intersect: output = a.intersection(b, isCancelled: cancelled)
        default: throw error
        }
        try Task.checkCancellation()
        let delta = output.signedVolume - a.signedVolume
        guard action == .join ? (delta > 1e-6 && delta < b.signedVolume - 1e-6) : delta < -1e-6 else { throw error }
        let faces = output.makeWatertight(isCancelled: cancelled).triangulate(isCancelled: cancelled).polygons
        try Task.checkCancellation()
        guard faces.count <= 1_500_000 else { throw CocoaError(.fileReadTooLarge) }
        var lookup: [SIMD3<Float>: UInt32] = [:]
        var body = Body(id: source.id, vertices: [], indices: [])
        for face in faces {
            guard face.vertices.count == 3 else { throw error }
            for vertex in face.vertices {
                let p = vertex.position
                let v = SIMD3(Float(p.x), Float(p.y), Float(p.z))
                if lookup[v] == nil {
                    lookup[v] = UInt32(body.vertices.count)
                    body.vertices.append(v)
                }
                guard let index = lookup[v] else { throw error }
                body.indices.append(index)
            }
        }
        try verify(vertices: body.vertices, indices: body.indices)
        return body
    }

    private static func exchange(_ input: [Body], steps: [FusionStep], endpoint: URL) async throws -> [Body] {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MakerDock-" + UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:root) }
        let data = try JSONEncoder().encode(Input(bodies:input,steps:steps))
        guard data.count <= 128_000_000 else { throw CocoaError(.fileReadTooLarge) }
        try data.write(to:root.appendingPathComponent("input.json"),options:.atomic)
        guard let program = Bundle.main.url(forResource:"FusionEdit",withExtension:"txt") else { throw CocoaError(.fileNoSuchFile) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let path = try encoder.encode(root.path)
        let script = try String(contentsOf:program,encoding:.utf8)
            .replacingOccurrences(of:"__WORKSPACE__",with:String(decoding:path,as:UTF8.self))
        let status = try await execute(script, endpoint:endpoint)
        guard status.trimmingCharacters(in:.whitespacesAndNewlines) == "ok" else {
            throw ShelfError.message(L("cad.invalid"))
        }
        let output = root.appendingPathComponent("result.json")
        let flags = try output.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard flags.isSymbolicLink == false, flags.isRegularFile == true, (flags.fileSize ?? Int.max) <= 160_000_000 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try JSONDecoder().decode([Body].self,from:Data(contentsOf:output))
    }

    static func verify(vertices: [SIMD3<Float>], indices: [UInt32]) throws {
        let error = ShelfError.message(L("cad.invalid"))
        guard !vertices.isEmpty, vertices.count <= 1_500_000, !indices.isEmpty, indices.count <= 4_500_000,
              indices.count.isMultiple(of:3), vertices.allSatisfy({ simd_length($0) < 1_000_000 }),
              indices.allSatisfy({ $0 < vertices.count }) else { throw error }
        var edges = [UInt64:Int8]()
        var volume: Double = 0
        let origin = vertices[0]
        for i in stride(from:0,to:indices.count,by:3) {
            let a = vertices[Int(indices[i])]-origin
            let b = vertices[Int(indices[i+1])]-origin
            let c = vertices[Int(indices[i+2])]-origin
            let normal = simd_cross(b-a,c-a)
            guard simd_length_squared(normal) > 1e-20 else { throw error }
            volume += Double(simd_dot(a,normal))
            for j in 0..<3 {
                let u = indices[i+j], v = indices[i+(j+1)%3]
                let key = (UInt64(min(u,v)) << 32) | UInt64(max(u,v))
                let direction: Int8 = u < v ? 1 : -1
                if let prior = edges[key] {
                    guard prior == -direction else { throw error }
                    edges[key] = 0
                } else { edges[key] = direction }
            }
        }
        guard abs(volume) > 0.000001, edges.values.allSatisfy({ $0 == 0 }) else { throw error }
    }
}
