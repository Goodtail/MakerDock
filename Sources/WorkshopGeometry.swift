import Foundation
import PlateShelfCore

struct ShapeDraft: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case box, cylinder, tray, resize }
    var kind: Kind = .box
    var x: Float = 60
    var y: Float = 40
    var z: Float = 20
    var wall: Float = 2
    enum Lid: String, Codable, CaseIterable { case open, fitted, hinged }
    var lid: Lid?
    var clearance: Float?
    var style: Lid { lid ?? .open }
    var gap: Float { clearance ?? 0.3 }
    var dimensions: SIMD3<Float> { [x,y,z] }
    var valid: Bool {
        guard [x,y,z].allSatisfy({ (0.1...1000).contains($0) }) else { return false }
        guard kind == .tray else { return style == .open }
        guard wall >= 0.3, 2 * wall < min(x,y), wall < z else { return false }
        if style == .open { return true }
        guard (0.15...0.6).contains(gap), wall >= 1.2 else { return false }
        if style == .hinged { return x >= 24 && z >= 6 }
        return z - wall >= 3 && min(x,y) > 4 * wall + 2 * gap + 1
    }

    func render(_ original: [PrintMesh], selection: Int?) throws -> [PrintMesh] {
        guard valid else { throw ShelfError.message(L(style == .open ? "workshop.invalid" : "case.invalid")) }
        if kind == .resize {
            guard let i = selection, original.indices.contains(i) else { throw ShelfError.message(L("workshop.select")) }
            var parts = original
            let bounds = parts[i].bounds, size = bounds.max - bounds.min
            guard min(size.x,size.y,size.z) > 0.00001 else { throw ShelfError.message(L("workshop.invalid")) }
            var anchor = (bounds.min + bounds.max) / 2
            anchor.z = bounds.min.z
            parts[i].vertices = parts[i].vertices.map { ($0 - anchor) * (dimensions / size) + anchor }
            return parts
        }
        if style != .open { return caseParts() }
        var points = [SIMD3<Float>](), triangles = [UInt32]()
        let sides = kind == .cylinder ? 64 : 4
        func ring(inset: Float, height: Float) {
            let a = x/2 - inset, b = y/2 - inset
            if kind == .cylinder {
                for i in 0..<sides {
                    let theta = Float(i) * .pi * 2 / Float(sides)
                    points.append([a*cos(theta), b*sin(theta), height])
                }
            } else { points += [[-a,-b,height],[a,-b,height],[a,b,height],[-a,b,height]] }
        }
        func connect(_ ring: Int) {
            for i in 0..<sides {
                let j = (i+1) % sides, start = ring * sides
                triangles += [i,j,j+sides,i,j+sides,i+sides].map { UInt32($0 + start) }
            }
        }
        func cap(_ ring: Int, reverse: Bool) {
            for i in 1..<(sides-1) {
                let face = reverse ? [0, i+1, i] : [0, i, i+1]
                triangles += face.map { UInt32($0 + ring*sides) }
            }
        }
        ring(inset: 0, height: 0)
        ring(inset: 0, height: z)
        cap(0, reverse: true)
        connect(0)
        if kind == .tray {
            ring(inset: wall, height: z)
            ring(inset: wall, height: wall)
            connect(1)
            connect(2)
            cap(3, reverse: false)
        } else { cap(1, reverse: false) }
        return [PrintMesh(name: kind.rawValue, vertices: points, indices: triangles)]
    }
}

struct WorkshopReply: Codable {
    struct Candidate: Codable {
        let title: String
        let url: String
        var page: URL? { try? MakerWorldLinkPolicy.canonicalPage(url, includeProfile: false) }
    }
    struct LidEdit: Codable {
        let style: ShapeDraft.Lid
        let clearance: Float?
    }
    var message: String
    var fusion: FusionPlan?
    var inspect: [MeshSectionRequest]?
    var pocket: PocketProposal?
    var lidEdit: LidEdit?
    var shape: ShapeDraft?
    var settings: ProcessValues?
    var candidates: [Candidate]?
    static func parse(_ text: String, context: WorkshopPrompt.Context? = nil) throws -> Self {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b, text.utf8.count < 64_000 else { throw ShelfError.message(L("workshop.retry")) }
        var reply = try JSONDecoder().decode(Self.self, from: Data(text[a...b].utf8))
        reply.candidates = Array((reply.candidates ?? []).filter { $0.page != nil }.prefix(5))
        if reply.inspect != nil || reply.fusion != nil {
            guard let context, context.imported, let geometry = context.geometry,
                  reply.shape == nil, reply.settings == nil, reply.lidEdit == nil, reply.pocket == nil else {
                throw ShelfError.message(L("cad.invalid"))
            }
            if let plan = reply.fusion {
                guard reply.inspect == nil, plan.valid(geometry.ids) else { throw ShelfError.message(L("cad.invalid")) }
            }
            if let requests = reply.inspect {
                guard context.remainingInspections > 0, (1...6).contains(requests.count),
                      requests.allSatisfy({ req in
                    guard (0...2).contains(req.axis), let body = geometry.bodies.first(where: { $0.id == req.part }) else { return false }
                    return req.at >= body.low[req.axis] && req.at <= body.high[req.axis]
                }) else { throw ShelfError.message(L("cad.invalid")) }
            }
        }
        if context?.geometry != nil, reply.shape != nil { throw ShelfError.message(L("cad.invalid")) }
        if let pocket = reply.pocket {
            guard context?.imported == true, pocket.valid(for: context?.pocketMM),
                  reply.shape == nil, reply.lidEdit == nil, reply.settings == nil else {
                throw ShelfError.message(L("edit.invalid"))
            }
        }
        if let edit = reply.lidEdit {
            guard reply.shape == nil, reply.settings == nil,
                  var current = context?.activeDraft, current.kind == .tray else { throw ShelfError.message(L("workshop.invalid")) }
            current.lid = edit.style
            if let gap = edit.clearance { current.clearance = gap }
            reply.shape = current
            reply.lidEdit = nil
        }
        if let context {
            if let shape = reply.shape, shape.kind == .resize, !context.imported || context.selected == nil {
                throw ShelfError.message(L("workshop.select"))
            }
            if reply.settings != nil && context.process == nil { throw ShelfError.message(L("workshop.invalid")) }
        }
        if reply.shape?.style != nil, reply.shape?.style != .open, reply.shape?.valid == false {
            throw ShelfError.message(L("case.invalid"))
        }
        if reply.shape != nil && reply.settings != nil { throw ShelfError.message(L("workshop.invalid")) }
        if reply.shape?.valid == false || reply.settings?.valid == false { throw ShelfError.message(L("workshop.invalid")) }
        return reply
    }
}
