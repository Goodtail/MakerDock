import XCTest
import PlateShelfCore
@testable import PlateShelf

final class WorkshopHistoryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func workshop(_ name: String) throws -> URL {
        let directory = root.appendingPathComponent(name + " ◆ 001/Workshop", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func testLegacyTurnsRemainAvailableAfterSavingDraft() throws {
        let folder = try workshop("Tray")
        let legacy = folder.appendingPathComponent("Conversation.json")
        let original = try JSONEncoder().encode([WorkshopTurn(question: "Tray?", reply: WorkshopReply(message: "Yes"))])
        try original.write(to: legacy)
        XCTAssertEqual(WorkshopEntry.discover(in: root).first?.title, "Tray")
        var record = try XCTUnwrap(WorkshopSession.load(at: folder))
        record.title = "Drawer insert"
        record.composer = "Add dividers"
        record.interrupted = true
        record.draft = ShapeDraft(kind: .tray, x: 91, y: 50, z: 17)
        record.modeling = true
        try record.write(to: folder)
        let restored = try XCTUnwrap(WorkshopSession.load(at: folder))
        XCTAssertEqual(restored.turns.first?.reply.message, "Yes")
        XCTAssertEqual(restored.composer, "Add dividers")
        XCTAssertTrue(restored.interrupted)
        XCTAssertTrue(restored.modeling)
        XCTAssertEqual(restored.draft, record.draft)
        XCTAssertEqual(try Data(contentsOf: legacy), original)
        XCTAssertEqual(WorkshopEntry.discover(in: root).map(\.title), ["Drawer insert"])
    }

    func testDamagedAndLinkedFoldersDoNotHideOtherChats() throws {
        let good = try workshop("Working")
        try WorkshopSession(title: "Tray").write(to: good)
        let malformed = try workshop("Broken")
        try Data([0]).write(to: malformed.appendingPathComponent("Conversation.json"))
        XCTAssertThrowsError(try WorkshopSession.load(at: malformed))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Alias ◆ 002"), withDestinationURL: good.deletingLastPathComponent())
        XCTAssertEqual(WorkshopEntry.discover(in: root).map(\.title), ["Tray"])
        XCTAssertNil(WorkshopSession.image("../photo.png", in: good))
    }

    @MainActor func testChatNavigationPersistsAcrossRelaunch() async throws {
        let model = LibraryViewModel(rootOverride: root)
        model.preferences.projectsPath = root.path
        let folder = try workshop("Existing")
        let item = ShelfItem(id: "sample", title: "Model", filename: "model.3mf", filePath: "Files/model.3mf")
        model.items = [item]
        try WorkshopSession(title: "First", sourceID: item.id).write(to: folder)
        model.selectFilter(.workshop)
        await model.chatRefresh?.value
        XCTAssertEqual(model.workshop?.source?.id, item.id)
        model.newChat()
        XCTAssertNil(model.workshop?.directory)
        let other = try workshop("Another")
        let session = WorkshopSession(title: "Second", composer: "Unsent")
        try session.write(to: other)
        model.rememberChat(try XCTUnwrap(model.workshop), folder: other, session: session)
        model.selectFilter(.all)
        model.selectFilter(.workshop)
        XCTAssertEqual(model.workshop?.directory?.path, other.path)
        model.selectChat(try XCTUnwrap(model.chats.first { $0.title == "First" }))
        let relaunched = LibraryViewModel(rootOverride: root)
        relaunched.preferences.projectsPath = root.path
        relaunched.selectFilter(.workshop)
        await relaunched.chatRefresh?.value
        XCTAssertEqual(relaunched.chats.count, 2)
        XCTAssertEqual(relaunched.workshop?.directory?.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
        let entry = try XCTUnwrap(relaunched.chats.first { $0.title == "Second" })
        relaunched.selectChat(entry)
        let restored = try XCTUnwrap(relaunched.workshop?.directory)
        XCTAssertEqual(try WorkshopSession.load(at: restored)?.composer, "Unsent")
    }
}
