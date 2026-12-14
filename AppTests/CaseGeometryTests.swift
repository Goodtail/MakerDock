import XCTest
import simd
import PlateShelfCore
@testable import PlateShelf

final class CaseGeometryTests: XCTestCase {
    func testLidsRemainTwoManifoldPartsIn3MF() throws {
        for style in [ShapeDraft.Lid.hinged, .fitted] {
            let draft = ShapeDraft(kind: .tray, lid: style)
            let parts = try draft.render([], selection: nil)
            XCTAssertEqual(parts.count, 2)
            XCTAssertGreaterThan(parts[0].bounds.min.y - parts[1].bounds.max.y, 5)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".3mf")
            defer { try? FileManager.default.removeItem(at: file) }
            try PrintMesh.write(parts, title: "Tray", to: file)
            let loaded = try PrintMesh.read(file)
            XCTAssertEqual(loaded.map(\.name), parts.map(\.name))
            for part in loaded {
                XCTAssertEqual(part.bounds.min.z, 0)
                var edges = Set<[UInt32]>()
                var volume: Float = 0
                for index in stride(from: 0, to: part.indices.count, by: 3) {
                    let ids = Array(part.indices[index...index+2])
                    let v = ids.map { part.vertices[Int($0)] }
                    let n = simd_cross(v[1]-v[0], v[2]-v[0])
                    XCTAssertGreaterThan(simd_length(n), 0.00001)
                    volume += simd_dot(v[0], n) / 6
                    for j in 0..<3 { XCTAssertTrue(edges.insert([ids[j],ids[(j+1)%3]]).inserted) }
                }
                XCTAssertGreaterThan(volume, 0)
                for edge in edges { XCTAssertTrue(edges.contains([edge[1],edge[0]])) }
                XCTAssertEqual(part.vertices.count - edges.count/2 + part.indices.count/3,
                               style == .fitted ? 2 : (part.name == "Hinge body" ? -2 : 0))
            }
        }
    }

    func testFittedLipAndLegacyTray() throws {
        let data = Data(#"{"kind":"tray","x":60,"y":40,"z":20,"wall":2}"#.utf8)
        var draft = try JSONDecoder().decode(ShapeDraft.self, from: data)
        XCTAssertEqual(try draft.render([], selection: nil).count, 1)
        draft.lid = .fitted
        let assembly = draft.assembled(try draft.render([], selection: nil), degrees: 0)
        let lip = assembly[1].vertices.filter { $0.z < draft.z }
        XCTAssertEqual(draft.inside, [56,36,18])
        XCTAssertEqual(try XCTUnwrap(lip.map(\.x).max()), 27.7, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(lip.map(\.y).max()), 17.7, accuracy: 0.001)
        XCTAssertEqual(assembly[1].bounds.min.z, 17.5)
        draft.clearance = -0.3
        XCTAssertFalse(draft.valid)
        draft.clearance = 0.3
        draft.z = 3
        XCTAssertFalse(draft.valid)
    }

    func testHingeSweepAndPinClearance() throws {
        for gap: Float in [0.15,0.3,0.6] {
            let draft = ShapeDraft(kind: .tray, lid: .hinged, clearance: gap)
            let parts = try draft.render([], selection: nil)
            let closed = draft.assembled(parts, degrees: 0)
            let axis = draft.hingeAxis
            for part in closed {
                let channel = part.vertices.filter { abs($0.y-axis.y) < 1.6 && abs($0.z-axis.z) < 1.6 }
                XCTAssertFalse(channel.isEmpty)
                for p in channel {
                    XCTAssertEqual(max(abs(p.y-axis.y), abs(p.z-axis.z)), 0.875 + gap, accuracy: 0.0001)
                }
            }
            let bodyLugs = closed[0].vertices.filter { $0.y > draft.y/2 }
            let lidLug = closed[1].vertices.filter { $0.y > draft.y/2 }
            let axialGap = try XCTUnwrap(bodyLugs.map { abs($0.x) }.min()) - XCTUnwrap(lidLug.map { abs($0.x) }.max())
            XCTAssertEqual(axialGap, gap, accuracy: 0.001)
            for degree in 0...90 {
                let lid = draft.assembled(parts, degrees: Float(degree))[1]
                // The lid must stay above or behind the body. Only the central
                // knuckle may dip below the outer knuckles' maximum height.
                let solid = lid.vertices.filter { $0.y <= draft.y/2 }
                XCTAssertTrue(solid.allSatisfy { $0.z >= draft.z - 0.001 })
                let outer = lid.vertices.filter { abs($0.x) > draft.x/6 }
                XCTAssertTrue(outer.allSatisfy { $0.y < draft.y/2 + 2 || $0.z > closed[0].bounds.max.z })
            }
        }
    }
}
