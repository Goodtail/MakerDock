import Foundation
import PlateShelfCore

/// Axis-aligned solid cells share vertices and cancel internal faces. Matching
/// subdivisions across the entire part avoid T-junctions at the hinge roots.
private struct SolidGrid {
    let name: String
    let xs, ys, zs: [Float]
    init(_ name: String, x: [Float], y: [Float], z: [Float]) {
        self.name = name
        xs = Set(x).sorted()
        ys = Set(y).sorted()
        zs = Set(z).sorted()
    }

    func mesh(contains: (Float, Float, Float) -> Bool) -> PrintMesh {
        var vertices = [SIMD3<Float>]()
        var indices = [UInt32]()
        var ids = [SIMD3<Int32>: UInt32]()
        typealias Cell = SIMD3<Int32>
        func id(_ p: Cell) -> UInt32 {
            if let existing = ids[p] { return existing }
            let index = UInt32(vertices.count)
            vertices.append([xs[Int(p.x)], ys[Int(p.y)], zs[Int(p.z)]])
            ids[p] = index
            return index
        }
        let axes: [Cell] = [[1,0,0], [0,1,0], [0,0,1]]
        var cells = [Cell]()
        for i in 1..<xs.count {
            for j in 1..<ys.count {
                for k in 1..<zs.count where contains((xs[i-1]+xs[i])/2, (ys[j-1]+ys[j])/2, (zs[k-1]+zs[k])/2) {
                    cells.append([Int32(i-1),Int32(j-1),Int32(k-1)])
                }
            }
        }
        let occupied = Set(cells)
        for cell in cells {
            for axis in 0..<3 {
                let u = axes[(axis+1)%3], v = axes[(axis+2)%3], n = axes[axis]
                for top in [false, true] where !occupied.contains(top ? cell &+ n : cell &- n) {
                    let p = top ? cell &+ n : cell
                    let a = id(p), b = id(p &+ u), c = id(p &+ u &+ v), d = id(p &+ v)
                    indices += top ? [a,b,c,a,c,d] : [a,c,b,a,d,c]
                }
            }
        }
        return PrintMesh(name: name, vertices: vertices, indices: indices)
    }
}

extension ShapeDraft {
    var pinDiameter: Float { 1.75 }
    var pinChannel: Float { pinDiameter + 2 * gap }
    var lidThickness: Float { style == .hinged ? max(4, wall) : wall }
    var hingeAxis: SIMD3<Float> { [0, y/2 + 5, z + gap] }
    private var lidOffset: Float { y + 8 + (style == .hinged ? 8 : 0) }
    var inside: SIMD3<Float> { [x-2*wall, y-2*wall, z-wall] }

    func caseParts() -> [PrintMesh] {
        let a = x/2, b = y/2
        let innerX = a-wall, innerY = b-wall
        let thickness = lidThickness
        var body: PrintMesh
        var lid: PrintMesh
        if style == .fitted {
            body = SolidGrid("Body", x: [-a,-innerX,innerX,a], y: [-b,-innerY,innerY,b], z: [0,wall,z]).mesh { i,j,k in
                k < wall || abs(i) > innerX || abs(j) > innerY
            }
            let lipX = innerX-gap, lipY = innerY-gap
            let holeX = lipX-wall, holeY = lipY-wall
            lid = SolidGrid("Fitted lid", x: [-a,-lipX,-holeX,holeX,lipX,a], y: [-b,-lipY,-holeY,holeY,lipY,b],
                            z: [0,thickness,thickness+2.5]).mesh { i,j,k in
                k < thickness || (abs(i) < lipX && abs(j) < lipY && (abs(i) > holeX || abs(j) > holeY))
            }
        } else {
            // Two outer knuckles on the body and one on the lid. An external
            // 1.75 mm filament pin passes through three coaxial square channels.
            // Both halves print flat. Each channel roof bridges only its width.
            let mid = x/6, half = pinChannel/2, axis = hingeAxis.y
            let rear = [b,b+2,axis-half,axis+half,b+8]
            let baseZ = hingeAxis.z, lidZ = thickness + gap
            body = SolidGrid("Hinge body", x: [-a,-innerX,-mid-gap,mid+gap,innerX,a],
                             y: [-b,-innerY,innerY] + rear, z: [0,wall,baseZ-half,z,baseZ+half,baseZ+3.2]).mesh { i,j,k in
                if j < b { return k < z && (k < wall || abs(i) > innerX || abs(j) > innerY) }
                guard abs(i) > mid+gap, j > b+2 || k < z else { return false }
                return abs(j-axis) > half || abs(k-baseZ) > half
            }
            lid = SolidGrid("Hinge lid", x: [-a,-mid,mid,a], y: [-b] + rear,
                            z: [0,lidZ-half,thickness,lidZ+half,lidZ+3.2]).mesh { i,j,k in
                if j < b { return k < thickness }
                guard abs(i) < mid, j > b+2 || k < thickness else { return false }
                return abs(j-axis) > half || abs(k-lidZ) > half
            }
        }
        lid.vertices = lid.vertices.map { $0 - SIMD3<Float>(0, lidOffset, 0) }
        return [body, lid]
    }

    /// Assembly is display-only. The 3MF always contains separated, bed-down parts.
    func assembled(_ parts: [PrintMesh], degrees: Float) -> [PrintMesh] {
        guard style != .open, parts.count == 2 else { return parts }
        var result = parts
        let angle = degrees * .pi / 180
        let c = cos(angle), s = sin(angle)
        result[1].vertices = parts[1].vertices.map { point in
            let closed = SIMD3<Float>(-point.x, point.y + lidOffset, z + lidThickness - point.z)
            if style == .fitted { return closed }
            let v = closed + SIMD3<Float>(0,0,2*gap) - hingeAxis
            return hingeAxis + SIMD3<Float>(v.x, c*v.y + s*v.z, -s*v.y + c*v.z)
        }
        return result
    }
}
