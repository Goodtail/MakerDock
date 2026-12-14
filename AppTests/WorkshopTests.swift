import XCTest
import SwiftUI
import PlateShelfCore
@testable import PlateShelf

final class WorkshopTests: XCTestCase {
    @MainActor
    func testRetiredProcessFieldsSurviveDetachAndCannotEditReplacement() throws {
        let initial = try JSONDecoder().decode(ProcessValues.self, from: Data(#"{"layer":0.2,"walls":3,"infill":15}"#.utf8))
        var current: ProcessValues? = initial
        var revision = UUID()
        let settings = Binding(get: { current }, set: { current = $0 })
        let identity = Binding(get: { revision }, set: { revision = $0 })
        let fields = try XCTUnwrap(settings.forCurrentPreview(identity))
        let layer = fields.layer
        let walls = fields.walls
        let infill = fields.infill
        walls.wrappedValue = 4
        XCTAssertEqual(current?.walls, 4)

        current = nil
        XCTAssertNil(settings.forCurrentPreview(identity))
        XCTAssertEqual(layer.wrappedValue, initial.layer)
        infill.wrappedValue = 90
        XCTAssertNil(current)

        revision = UUID()
        current = initial
        let replacement = try XCTUnwrap(settings.forCurrentPreview(identity))
        replacement.layer.wrappedValue = 0.16
        XCTAssertEqual(layer.wrappedValue, initial.layer)
        layer.wrappedValue = 0.3
        walls.wrappedValue = 7
        XCTAssertEqual(current?.layer, 0.16)
        XCTAssertEqual(current?.walls, initial.walls)
    }

    func testGeneratedShapesAreClosedAndRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for kind in [ShapeDraft.Kind.box, .cylinder, .tray] {
            let draft = ShapeDraft(kind: kind)
            let part = try XCTUnwrap(draft.render([], selection: nil).first)
            var edges = Set<[UInt32]>()
            for i in stride(from: 0, to: part.indices.count, by: 3) {
                let face = Array(part.indices[i...i+2])
                for j in 0...2 { XCTAssertTrue(edges.insert([face[j],face[(j+1)%3]]).inserted) }
            }
            for edge in edges { XCTAssertTrue(edges.contains(Array(edge.reversed()))) }
            let url = folder.appendingPathComponent(kind.rawValue + ".3mf")
            try PrintMesh.write([part], title: "Project", to: url)
            let loaded = try XCTUnwrap(PrintMesh.read(url).first)
            XCTAssertEqual(loaded.bounds.max - loaded.bounds.min, draft.dimensions)
        }
    }

    func testPartResizeKeepsOtherPartsAndBase() throws {
        let box = try ShapeDraft().render([], selection: nil)[0]
        let resized = try ShapeDraft(kind: .resize, x: 80, y: 30, z: 12).render([box,box], selection: 1)
        XCTAssertEqual(resized[0].vertices, box.vertices)
        XCTAssertEqual(resized[1].bounds.min.z, box.bounds.min.z)
        XCTAssertEqual(resized[1].bounds.max - resized[1].bounds.min, [80,30,12])
        XCTAssertThrowsError(try ShapeDraft(kind: .resize).render([box], selection: 1))
    }

    func testReplyLimits() throws {
        let reply = try WorkshopReply.parse(#"{"message":"Try these","candidates":[{"title":"bad","url":"file:///tmp/x"},{"title":"good","url":"https://makerworld.com/en/models/123-box"}]}"#)
        XCTAssertEqual(reply.candidates?.count, 1)
        XCTAssertThrowsError(try WorkshopReply.parse(#"{"message":"bad","shape":{"kind":"tray","x":10,"y":50,"z":10,"wall":6}}"#))
        XCTAssertThrowsError(try WorkshopReply.parse(#"{"message":"bad","shape":{"kind":"script"}}"#))
    }
}

extension WorkshopTests {
    func testStudioProjectVersionComparison() throws {
        let original = URL(fileURLWithPath: "/Applications/BambuStudio.app/Contents/Resources/calib/pressure_advance/pa_pattern.3mf")
        guard FileManager.default.fileExists(atPath: original.path) else { throw XCTSkip("No local Studio sample") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".3mf")
        defer { try? FileManager.default.removeItem(at: file) }
        let old = try VersionSummary(at: original)
        var next = try XCTUnwrap(old.process)
        next.infill = 23
        try next.copy(original, to: file)
        let new = try VersionSummary(at: file)
        XCTAssertEqual(old.model, new.model)
        XCTAssertNotEqual(old.settings, new.settings)
        XCTAssertEqual(new.process?.infill, 23)
        XCTAssertFalse(try PrintMesh.read(file).isEmpty)
    }
}
