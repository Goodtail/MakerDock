import XCTest
@testable import PlateShelf

final class WorkshopPromptTests: XCTestCase {
    private let draft = ShapeDraft(kind: .tray, x: 68, y: 43, z: 19, wall: 1.8, lid: .open, clearance: 0.4)

    private var context: WorkshopPrompt.Context {
        WorkshopPrompt.Context(title: "Test project", printerPreset: "0.4 mm", processPreset: "0.2 mm",
                               materials: ["PLA"], parts: 1, selected: nil, activeDraft: draft, process: nil, imported: false)
    }

    func testFollowUpPreservesAppliedTrayAndResolvesBeforeSaving() throws {
        let edit = try WorkshopReply.parse(#"{"message":"OK","lidEdit":{"style":"hinged"}}"#, context: context)
        let shape = try XCTUnwrap(edit.shape)
        XCTAssertNil(edit.lidEdit)
        XCTAssertEqual(shape.dimensions, draft.dimensions)
        XCTAssertEqual(shape.wall, draft.wall)
        XCTAssertEqual(shape.gap, draft.gap)
        XCTAssertEqual(try shape.render([], selection: nil).count, 2)
        XCTAssertEqual(try JSONDecoder().decode(WorkshopReply.self, from: JSONEncoder().encode(edit)).shape, shape)
        XCTAssertThrowsError(try WorkshopReply.parse(#"{"message":"Bad","lidEdit":{"style":"fitted","clearance":4}}"#, context: context))
        XCTAssertThrowsError(try WorkshopReply.parse(#"{"message":"Bad","lidEdit":{"style":"hinged"}}"#))
    }

    func testDesignContextAndInstructionsAreSeparate() throws {
        let message = "뚜껑도 달아줘"
        let history = [WorkshopTurn(question: "Tray", reply: WorkshopReply(message: "OK", shape: ShapeDraft(kind: .tray)))]
        let input = try WorkshopPrompt.input(message, context: context, turns: history, search: false)
        let config = try WorkshopPrompt.configuration()
        XCTAssertTrue(config.hasPrefix("developer_instructions="))
        XCTAssertFalse(config.contains(context.title))
        XCTAssertFalse(config.contains("\n"))
        let data = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String:Any])
        XCTAssertEqual(data["request"] as? String, message)
        XCTAssertEqual((data["cavityMM"] as? [Float])?.count ?? (data["cavityMM"] as? [NSNumber])?.count, 3)
        XCTAssertTrue(input.contains("proposedShape"))
        XCTAssertTrue(input.contains("activeDraft"))
        XCTAssertTrue(input.contains("clearance"))
    }
}
