import XCTest
@testable import PlateShelf

final class WorkshopModelTests: XCTestCase {
    func testOptionsAreLimitedToAdvertisedModelsAndEfforts() throws {
        let response = """
        {"id":1,"result":{}}
        {"id":2,"result":{"data":[
        {"model":"gpt-example","displayName":"GPT Example","defaultReasoningEffort":"low",
        "isDefault":true,"supportedReasoningEfforts":[{"reasoningEffort":"low"},{"reasoningEffort":"high"}]},
        {"model":"hidden","displayName":"Hidden","defaultReasoningEffort":"low",
        "isDefault":false,"hidden":true,"supportedReasoningEfforts":[]}]}}
        """
        let data = Data(response.split(separator: "\n").dropFirst().joined().utf8)
        let models = try XCTUnwrap(WorkshopModel.decodeList(data))
        XCTAssertEqual(models.map(\.id), ["gpt-example"])
        XCTAssertEqual(WorkshopChoice().resolved(in: models)?.defaultReasoningEffort, "low")
        XCTAssertEqual(try WorkshopChoice().arguments(in: []), [])
        XCTAssertEqual(try WorkshopChoice().arguments(in: models),
                       ["--model", "gpt-example", "-c", "model_reasoning_effort=\"low\""])
        let choice = WorkshopChoice(model: "gpt-example", effort: "high")
        XCTAssertEqual(try choice.arguments(in: models), ["--model", "gpt-example", "-c", "model_reasoning_effort=\"high\""])
        XCTAssertThrowsError(try WorkshopChoice(model: "removed").arguments(in: models))
        XCTAssertThrowsError(try WorkshopChoice(model: "gpt-example", effort: "max").arguments(in: models))
        let session = WorkshopSession(title: "Test", choice: choice)
        let disk = try JSONEncoder().encode(session)
        XCTAssertEqual(try JSONDecoder().decode(WorkshopSession.self, from: disk).choice, choice)
        XCTAssertNil(try JSONDecoder().decode(WorkshopSession.self, from: JSONEncoder().encode(WorkshopSession(title: "Older"))).choice)
    }
}
