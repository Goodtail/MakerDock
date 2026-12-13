import XCTest
import SceneKit
import PlateShelfCore
@testable import PlateShelf

final class WorkshopRenderTests: XCTestCase {
    func testRimAndWallsKeepSharpNormals() throws {
        let tray = try ShapeDraft(kind: .tray).render([], selection: nil)[0]
        let corners = MeshDisplay.corners(tray)
        XCTAssertEqual(corners.count, tray.indices.count)
        let edge = corners.filter { $0.position == [28,20,-18] }
        XCTAssertEqual(Set(edge.map { $0.normal.rounded(.toNearestOrAwayFromZero) }), Set([[0,1,0], [-1,0,0], [0,0,1]] as [SIMD3<Float>]))
        XCTAssertEqual(corners.filter { $0.position.y == 2 && $0.normal.y > 0.9999 }.count, 6)
    }

    @MainActor func testPreview() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let parts = try ShapeDraft(kind: .tray).render([], selection: nil)
        let (scene, camera, _) = MeshDisplay.scene(parts, selected: 0)
        scene.background.contents = NSColor(white: 0.14, alpha: 1)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        let photo = renderer.snapshot(atTime: 0, with: CGSize(width: 840, height: 620), antialiasingMode: .multisampling4X)
        let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(photo.tiffRepresentation)))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("MakerDock-LayoutQA.noindex")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: file.appendingPathComponent("workspace-tray.png"))
        let center = try XCTUnwrap(image.colorAt(x: image.pixelsWide/2, y: image.pixelsHigh/2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(center.blueComponent, center.redComponent + 0.1)
    }
}
