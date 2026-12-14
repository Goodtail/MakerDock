import XCTest
import PlateShelfCore
@testable import PlateShelf

// Opt in only. These tests create and close synthetic Fusion documents.
// The chat test also sends a generated cylinder and a short instruction to Codex.
final class LiveFusionProbe: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["MAKERDOCK_LIVE_FUSION"] == "1" else {
            throw XCTSkip("Requires a running local Fusion MCP server and Codex sign-in")
        }
    }
    func testAssemblyAndMultipleOperations() async throws {
        let base = try ShapeDraft(kind:.box,x:60,y:40,z:10).render([],selection:nil)[0]
        let tray = try ShapeDraft(kind:.tray,x:60,y:35,z:30).render([],selection:nil)[0]
        let plan = FusionPlan(steps:[
            .init(action:.cut,part:1,tool:.cylinder,center:[0,0,5],size:[8,8,14]),
            .init(action:.join,part:1,tool:.box,center:[-15,0,14],size:[6,8,12])])
        let result = try await FusionWorkshop.edit([base,tray],plan:plan,endpoint:FusionWorkshop.endpoint(nil))
        XCTAssertEqual(result[1].vertices,tray.vertices)
        XCTAssertEqual(result[0].bounds.max.z,20,accuracy:0.01)
        XCTAssertGreaterThan(result[0].vertices.count,base.vertices.count)
        let second = FusionPlan(steps:[
            .init(action:.transform,part:2,offset:[0,0,5],lower:[-31,-18,29.9],upper:[31,18,30.1]),
            .init(action:.cut,part:2,tool:.profile,center:[0,-17,20],size:[10,8,8],rotation:[90,0,0],outline:[[-5,-4],[5,-4],[0,4]])])
        let edited = try await FusionWorkshop.edit(result,plan:second,endpoint:FusionWorkshop.endpoint(nil))
        XCTAssertEqual(edited[1].bounds.max.z,35,accuracy:0.01)
        XCTAssertEqual(edited[0].vertices,result[0].vertices)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".3mf")
        defer { try? FileManager.default.removeItem(at:output) }
        try PrintMesh.write(edited,title:"Synthetic",to:output)
        let read = try PrintMesh.read(output)
        XCTAssertEqual(read[1].vertices,edited[1].vertices)
        XCTAssertEqual(read[0].indices,edited[0].indices)
    }

    func testRoundCutWithCoplanarCaps() async throws {
        let meshes = try ShapeDraft(kind: .cylinder, x: 48, y: 48, z: 12).render([], selection: nil)
        let plan = FusionPlan(steps: [
            .init(action: .cut, part: 1, tool: .cylinder, center: [10,0,6], size: [6,6,16])
        ])
        let result = try await FusionWorkshop.edit(meshes, plan: plan, endpoint: FusionWorkshop.endpoint(nil))
        XCTAssertEqual(result.first?.bounds.max.z, 12)
    }

    @MainActor func testInstructionsThroughChatAndFusion() async throws {
        let client = WorkshopClient()
        await client.check()
        XCTAssertTrue(client.signedIn)
        let meshes = try ShapeDraft(kind:.cylinder,x:48,y:48,z:12).render([],selection:nil)
        let pick = SurfacePoint(part:1,point:[10,0,12],normal:[0,0,1])
        let context = WorkshopPrompt.Context(title:"Fixture",printerPreset:"",processPreset:"",materials:[],parts:1,selected:"1",activeDraft:nil,process:nil,imported:true,geometry:GeometryBrief(meshes,selected:0,pick:pick))
        let reply = try await client.ask("지금 찍은 점에 수직으로 지름 6mm 관통구멍 하나만 뚫어줘.", context:context, turns:[],image:nil,search:false,choice:WorkshopChoice(),meshes:meshes)
        let plan = try XCTUnwrap(reply.fusion)
        XCTAssertEqual(plan.steps.first?.action,.cut)
        XCTAssertEqual(plan.steps.first?.tool,.cylinder)
        XCTAssertEqual(plan.steps.first?.center?.x,10)
        XCTAssertEqual(plan.steps.first?.size?.x,6)
        let edited = try await FusionWorkshop.edit(meshes,plan:plan,endpoint:FusionWorkshop.endpoint(nil))
        let section = try GeometryBrief.section(.init(part:1,axis:2,at:6),in:edited,limit:10000)
        let inner = section.segments.flatMap({$0}).filter { abs($0.x-10)<4 && abs($0.y)<4 }
        XCTAssertFalse(inner.isEmpty)
        XCTAssertEqual(try XCTUnwrap(inner.map(\.x).min()),7,accuracy:0.05)
        XCTAssertEqual(try XCTUnwrap(inner.map(\.x).max()),13,accuracy:0.05)
    }
}
