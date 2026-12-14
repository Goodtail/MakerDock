import XCTest
@testable import PlateShelfCore

final class InsertPocketTests: XCTestCase {
    func testInsetKeepsRoofAndOriginal() throws {
        var vertices = [SIMD3<Float>]()
        var faces = [UInt32]()
        for radius: Float in [18,10] {
            let start = vertices.count
            for z: Float in radius == 18 ? [0,20] : [6,12] {
                for i in 0..<16 {
                    let a = Float(i) * Float.pi / 8
                    vertices.append([cos(a)*radius,sin(a)*radius,z])
                }
            }
            func triangle(_ a: Int,_ b: Int,_ c: Int) {
                faces += (start == 0 ? [a,b,c] : [c,b,a]).map { UInt32(start+$0) }
            }
            for i in 0..<16 {
                let j = (i+1)%16
                triangle(i,j,i+16); triangle(j,j+16,i+16)
                if i > 0 && j > 0 { triangle(0,j,i); triangle(16,i+16,j+16) }
            }
        }
        let mesh = PrintMesh(name: "test", vertices: vertices, indices: faces)
        let pocket = try XCTUnwrap(InsertPocket.detect(mesh).first)
        XCTAssertThrowsError(try pocket.resized(mesh, width: 30, depth: 3))
        let edited = try pocket.resized(mesh,width: 15.3, depth: 3.2)
        XCTAssertEqual(edited.vertices.prefix(32), mesh.vertices.prefix(32))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("original.3mf"), out = root.appendingPathComponent("new.3mf")
        try PrintMesh.write([mesh], title: "test", to: url)
        let data = try Data(contentsOf: url)
        try PrintMesh.copyEditedProject(url, to: out, original: mesh, changed: edited)
        XCTAssertThrowsError(try PrintMesh.copyEditedProject(url, to: out, original: mesh, changed: edited))
        let after = try XCTUnwrap(InsertPocket.detect(PrintMesh.read(out)[0]).first)
        XCTAssertEqual(after.roof,12,accuracy:0.001)
        XCTAssertEqual(after.width,15.3,accuracy:0.001)
        XCTAssertEqual(after.height,3.2,accuracy:0.001)
        XCTAssertEqual(try Data(contentsOf: url), data)
    }
}
