import Foundation
import ZIPFoundation
import simd

/// Only edits an enclosed, inward-wound, convex, vertical polygonal pocket.
/// The roof (and therefore the pause layer) stays fixed. No face is reindexed.
public struct InsertPocket: Sendable {
    public let indices: [Int]
    public let center: SIMD2<Float>
    public let width, floor, roof: Float
    public var height: Float { roof - floor }

    public static func detect(_ part: PrintMesh) -> [Self] {
        let vertices = part.vertices, faces = part.indices
        guard vertices.count < 500_000, faces.count.isMultiple(of: 3),
              faces.allSatisfy({ Int($0) < vertices.count }) else { return [] }
        var parents = Array(vertices.indices)
        func root(_ i: Int) -> Int {
            var j = i
            while j != parents[j] { parents[j] = parents[parents[j]]; j = parents[j] }
            return j
        }
        for i in stride(from: 0, to: faces.count, by: 3) {
            let a = root(Int(faces[i]))
            for j in 1...2 { parents[root(Int(faces[i+j]))] = a }
        }
        var groups = [Int: [Int]]()
        for i in vertices.indices { groups[root(i), default: []].append(i) }
        guard groups.count > 1, groups.count < 4096 else { return [] }
        var volume = [Int: Float]()
        for i in stride(from: 0, to: faces.count, by: 3) {
            let a = Int(faces[i]), key = root(a), origin = vertices[key]
            volume[key, default: 0] += simd_dot(vertices[a]-origin,
                simd_cross(vertices[Int(faces[i+1])]-origin, vertices[Int(faces[i+2])]-origin))
        }
        let bounds = part.bounds
        guard let outer = volume.max(by: { abs($0.value) < abs($1.value) })?.value else { return [] }
        return groups.compactMap { key, ids -> InsertPocket? in
            guard (volume[key] ?? 0) * outer < 0, (16...2048).contains(ids.count), ids.count.isMultiple(of: 2) else { return nil }
            let p = ids.map { vertices[$0] }
            guard let low = p.map(\.z).min(), let high = p.map(\.z).max(), low > bounds.min.z, high < bounds.max.z, high-low > 0.1 else { return nil }
            var ring = p.filter { abs($0.z-low) < 0.001 }.map { SIMD2($0.x,$0.y) }
            let top = p.filter { abs($0.z-high) < 0.001 }.map { SIMD2($0.x,$0.y) }
            guard ring.count == ids.count/2, top.count == ring.count else { return nil }
            let center = ring.reduce(.zero,+) / Float(ring.count)
            func ordered(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
                atan2(a.y-center.y,a.x-center.x) < atan2(b.y-center.y,b.x-center.x)
            }
            ring.sort(by: ordered)
            guard zip(ring,top.sorted(by: ordered)).allSatisfy({ simd_distance($0,$1) < 0.01 }) else { return nil }
            var minimum = Float.infinity, maximum: Float = 0
            for i in ring.indices {
                let a = ring[i]-center, b = ring[(i+1)%ring.count]-center
                let distance = (a.x*b.y-a.y*b.x)/simd_length(b-a)
                guard distance > 0.1 else { return nil }
                minimum = min(minimum, distance)
                maximum = max(maximum, simd_length(a))
            }
            guard maximum < minimum*1.12 else { return nil }
            return Self(indices: ids, center: center, width: 2*minimum, floor: low, roof: high)
        }.sorted { $0.indices[0] < $1.indices[0] }
    }

    public func resized(_ part: PrintMesh, width newWidth: Float, depth: Float) throws -> PrintMesh {
        guard newWidth >= 0.5, newWidth <= width, depth >= 0.4, depth <= height,
              indices.allSatisfy({ part.vertices.indices.contains($0) }) else { throw LibraryError.invalidSettings }
        var result = part
        for i in indices {
            let v = part.vertices[i]
            let xy = center + (SIMD2(v.x,v.y)-center)*(newWidth/width)
            result.vertices[i] = [xy.x,xy.y,abs(v.z-floor)<0.001 ? roof-depth : roof]
        }
        return result
    }
}

extension PrintMesh {
    /// Patch a single translated mesh in place inside a *copy* of its editable project.
    /// Abort if transforms, units or layout cannot be reconciled with the rendered vertices.
    public static func copyEditedProject(_ source: URL, to output: URL, original: PrintMesh, changed: PrintMesh) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: output.path), original.indices == changed.indices,
              original.vertices.count == changed.vertices.count, original.vertices.count <= 200_000 else { throw LibraryError.invalidSettings }
        let reader = try ThreeMFReader(url: source)
        guard try !reader.hasSliceData(), let entry = reader.entries["3d/3dmodel.model"],
              let data = try reader.read(entry.path, limit: 48_000_000),
              let xml = String(data: data, encoding: .utf8) else { throw LibraryError.invalidSettings }
        let tag = try NSRegularExpression(pattern: #"<vertex\s+[^<>]{1,512}/>"#)
        let matches = tag.matches(in: xml, range: NSRange(xml.startIndex..., in: xml))
        guard matches.count == original.vertices.count, !matches.isEmpty else { throw LibraryError.invalidSettings }
        let text = NSMutableString(string: xml)
        let coords = try NSRegularExpression(pattern: #"\b([xyz])\s*=\s*"([^"]+)""#)
        var offset: SIMD3<Float>?
        for i in matches.indices.reversed() {
            let range = matches[i].range, node = text.substring(with: range)
            let ns = node as NSString
            let fields = coords.matches(in: node, range: NSRange(location: 0, length: ns.length))
            var xyz = SIMD3<Float>(repeating: .nan)
            for field in fields {
                let key = ns.substring(with: field.range(at: 1))
                xyz[key == "x" ? 0 : (key == "y" ? 1 : 2)] = Float(ns.substring(with: field.range(at: 2))) ?? .nan
            }
            let delta = original.vertices[i]-xyz
            guard simd_length(delta - (offset ?? delta)) < 0.001 else { throw LibraryError.invalidSettings }
            offset = offset ?? delta
            if changed.vertices[i] != original.vertices[i] {
                let v = xyz + (changed.vertices[i] - original.vertices[i])
                guard fields.count == 3, simd_length(v) < 1_000_000 else { throw LibraryError.invalidSettings }
                let patch = NSMutableString(string: node)
                for field in fields.reversed() {
                    let k = ns.substring(with: field.range(at: 1))
                    patch.replaceCharacters(in: field.range(at: 2), with: String(v[k == "x" ? 0 : (k == "y" ? 1 : 2)]))
                }
                text.replaceCharacters(in: range, with: patch as String)
            }
        }
        let bytes = Data((text as String).utf8)
        let temp = output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".3mf")
        try fm.copyItem(at: source, to: temp)
        defer { try? fm.removeItem(at: temp) }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        do {
            let zip = try Archive(url: temp, accessMode: .update)
            guard let old = zip[entry.path] else { throw LibraryError.invalidSettings }
            try zip.remove(old)
            try zip.addEntry(with: entry.path, type: .file, uncompressedSize: Int64(bytes.count), compressionMethod: .deflate) { offset, count in
                bytes.subdata(in: Int(offset)..<Int(offset)+count)
            }
        }
        let loaded = try read(temp)
        guard loaded.count == 1, loaded[0].indices == changed.indices, loaded[0].vertices.count == changed.vertices.count,
              zip(loaded[0].vertices,changed.vertices).allSatisfy({ simd_distance($0,$1) < 0.001 }) else { throw LibraryError.invalidSettings }
        try fm.moveItem(at: temp, to: output)
    }
}
