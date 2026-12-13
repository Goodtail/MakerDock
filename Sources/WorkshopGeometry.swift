import Foundation
import PlateShelfCore

struct ShapeDraft: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case box, cylinder, tray, resize }
    var kind: Kind = .box
    var x: Float = 60
    var y: Float = 40
    var z: Float = 20
    var wall: Float = 2
    var dimensions: SIMD3<Float> { [x,y,z] }
    var valid: Bool {
        [x,y,z].allSatisfy { (0.1...1000).contains($0) } &&
        (kind != .tray || (wall >= 0.3 && 2 * wall < min(x,y) && wall < z))
    }

    func render(_ original: [PrintMesh], selection: Int?) throws -> [PrintMesh] {
        guard valid else { throw ShelfError.message(L("workshop.invalid")) }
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
    var message: String
    var shape: ShapeDraft?
    var settings: ProcessValues?
    var candidates: [Candidate]?
    static func parse(_ text: String) throws -> Self {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b, text.utf8.count < 64_000 else { throw ShelfError.message(L("workshop.retry")) }
        var reply = try JSONDecoder().decode(Self.self, from: Data(text[a...b].utf8))
        reply.candidates = Array((reply.candidates ?? []).filter { $0.page != nil }.prefix(5))
        if reply.shape != nil && reply.settings != nil { throw ShelfError.message(L("workshop.invalid")) }
        if reply.shape?.valid == false || reply.settings?.valid == false { throw ShelfError.message(L("workshop.invalid")) }
        return reply
    }
}
