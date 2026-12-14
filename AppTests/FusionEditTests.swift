import XCTest
import PlateShelfCore
@testable import PlateShelf

final class FusionEditTests: XCTestCase {
    func testSceneContextUsesActualPlateCoordinates() throws {
        let mesh = try ShapeDraft(kind:.tray,x:80,y:40,z:25).render([],selection:nil)[0]
        let p = SurfacePoint(part:1,point:[40,4,10],normal:[1,0,0])
        let geometry = GeometryBrief([mesh],selected:0,pick:p)
        XCTAssertEqual(geometry.pick?.normal,[1,0,0])
        XCTAssertEqual(geometry.bodies.first?.low,[-40,-20,0])
        XCTAssertEqual(geometry.sections.count,3)
        let section = try GeometryBrief.section(.init(part:1,axis:2,at:10),in:[mesh])
        XCTAssertEqual(section.total,16)
        XCTAssertTrue(section.segments.flatMap({$0}).contains { $0.x == 38 })
        XCTAssertThrowsError(try GeometryBrief.section(.init(part:1,axis:3,at:0),in:[mesh]))
    }

    func testPlanIsBoundToMeasuredParts() throws {
        let parts = try ShapeDraft(kind:.cylinder).render([],selection:nil)
        let context = WorkshopPrompt.Context(title:"A",printerPreset:"",processPreset:"",materials:[],parts:1,
                selected:nil,activeDraft:nil,process:nil,imported:true,geometry:GeometryBrief(parts,selected:0,pick:nil))
        let step = #"{"part":1,"action":"cut","tool":"box","center":[10,0,2],"size":[3,3,10]}"#
        let text = #"{"message":"Plan","fusion":{"steps":["# + step + "]}}"
        XCTAssertEqual(try WorkshopReply.parse(text,context:context).fusion?.targets,[1])
        XCTAssertThrowsError(try WorkshopReply.parse(text))
        for change in [("part\":1","part\":0"),("cut","script"),("[3,3,10]","[-3,3,10]"),("box","profile")] {
            XCTAssertThrowsError(try WorkshopReply.parse(text.replacingOccurrences(of:change.0,with:change.1),context:context))
        }
        let inspect = #"{"message":"Measure","inspect":[{"part":1,"axis":2,"at":3}]}"#
        XCTAssertEqual(try WorkshopReply.parse(inspect,context:context).inspect?.first?.at,3)
        XCTAssertThrowsError(try WorkshopReply.parse(inspect.replacingOccurrences(of:"at\":3",with:"at\":500"),context:context))
        XCTAssertThrowsError(try WorkshopReply.parse(#"{"message":"oops","shape":{"kind":"box","x":60,"y":40,"z":20,"wall":2}}"#,context:context))
    }

    func testTopologyAndSnapshotIdentity() throws {
        let mesh = try ShapeDraft(kind:.box).render([],selection:nil)[0]
        try FusionWorkshop.verify(vertices:mesh.vertices,indices:mesh.indices)
        XCTAssertThrowsError(try FusionWorkshop.verify(vertices:mesh.vertices,indices:Array(mesh.indices.dropLast(3))))
        XCTAssertThrowsError(try FusionWorkshop.verify(vertices:mesh.vertices,indices:mesh.indices+mesh.indices))
        let step = FusionStep(action:.transform,part:1,offset:[1,2,3],lower:[-1,-1,-1],upper:[1,1,1])
        let draft = WorkshopSession(title:"A",sourceID:"A",turns:[WorkshopTurn(question:"Test",
            reply:WorkshopReply(message:"Plan",fusion:FusionPlan(steps:[step])),meshKey:"original")],
            fusionDrafts:[UUID()],surface:SurfacePoint(part:1,point:[1,2,3],normal:[0,0,1]))
        var restored = try JSONDecoder().decode(WorkshopSession.self,from:JSONEncoder().encode(draft))
        XCTAssertTrue(restored.matchesDraft(draft))
        XCTAssertEqual(restored.turns.first?.reply.fusion?.steps,[step])
        restored.fusionDrafts = []
        XCTAssertFalse(restored.matchesDraft(draft))
    }

    func testClosedBooleanResultsAndMissedCuts() throws {
        func solid(_ shape: ShapeDraft, shift: SIMD3<Float> = .zero) throws -> FusionWorkshop.Body {
            let mesh = try shape.render([], selection: nil)[0]
            return .init(id: 1, vertices: mesh.vertices.map { $0 + shift }, indices: mesh.indices)
        }
        let base = try solid(ShapeDraft(kind: .box, x: 20, y: 20, z: 10))
        let tool = try solid(ShapeDraft(kind: .box, x: 20, y: 20, z: 10), shift: [10, 0, 0])
        let common = try FusionWorkshop.combine(base, tool, action: .intersect)
        XCTAssertEqual(common.vertices.map(\.x).min(), 0)
        XCTAssertEqual(common.vertices.map(\.x).max(), 10)
        let distant = try solid(ShapeDraft(kind: .box), shift: [100, 0, 0])
        XCTAssertThrowsError(try FusionWorkshop.combine(base, distant, action: .cut))
    }

    func testBundledFusionProgram() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource:"FusionEdit",withExtension:"txt"))
        let script = try String(contentsOf:url,encoding:.utf8)
        XCTAssertFalse(script.contains("meshCombineFeatures"))
        XCTAssertTrue(script.contains("addByTriangleMeshData"))
        XCTAssertFalse(script.contains("activeDocument"))
        XCTAssertFalse(script.contains("exec("))
    }
}
