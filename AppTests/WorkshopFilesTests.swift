import XCTest
import PlateShelfCore
@testable import PlateShelf

final class WorkshopFilesTests: XCTestCase {
    private let page = "https://makerworld.com/ko/models/123-model"
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }
    private func item(_ id: String) -> ShelfItem {
        var item = ShelfItem(id: id, title: "Model", filename: "same.3mf", filePath: "Files/model.3mf")
        item.makerWorldSource = MakerWorldSource(pageURL: page, profileURL: page + "#profileId-" + id)
        return item
    }
    func testProfileSelectionAndPrivateLinks() throws {
        let first = item("1"), other = item("2")
        let message = "이거 \(page)#profileId-1 수정"
        let url = try XCTUnwrap(WorkshopFiles.links(message).first)
        XCTAssertEqual(WorkshopFiles.match(url, items: [first,other])?.id, "1")
        XCTAssertNil(WorkshopFiles.match(url, items: [other]))
        XCTAssertNil(WorkshopFiles.match(url, items: [first,first]))
        XCTAssertNil(WorkshopFiles.match(try XCTUnwrap(URL(string: page)), items: [first,other]))
        XCTAssertEqual(WorkshopFiles.withoutLinks(message), "이거  수정")
        XCTAssertEqual(WorkshopFiles.draftText(page + "?ref=test"), page)
        XCTAssertTrue(WorkshopFiles.links("https://unknown.example/x.3mf").isEmpty)
        let remote = "https://public-cdn.bblmw.com/part.3mf?signature=temporary"
        XCTAssertEqual(WorkshopFiles.links(remote).count, 1)
        XCTAssertEqual(WorkshopFiles.draftText("test " + remote), "test ")
    }

    @MainActor func testPendingDownloadReturnsOnlyToOriginatingChat() throws {
        let model = LibraryViewModel(rootOverride: root)
        model.preferences.projectsPath = root.path
        let folder = root.appendingPathComponent("Sample ◆ 001/Workshop")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = page + "#profileId-1"
        try WorkshopSession(title: "Keep", composer: target + " change height", editing: true).write(to: folder)
        model.workshop = WorkshopProject(source: nil, directory: folder)
        model.items = [item("1"),item("2")]
        XCTAssertEqual(MakerWorldBrowser.workshopPage(source: URL(string: page), visible: URL(string: target))?.absoluteString, target)
        XCTAssertEqual(MakerWorldBrowser.workshopPage(source: URL(string: target), visible: URL(string: page + "#profileId-2"))?.absoluteString, target)
        let id = try XCTUnwrap(model.workshop?.id)
        model.workshopDownload = (target, id, Date())
        model.finishWorkshopDownload("2", page: URL(string: page + "#profileId-2"))
        model.finishWorkshopDownload("2", page: URL(string: target))
        XCTAssertNil(try WorkshopSession.load(at: folder)?.sourceID)
        model.finishWorkshopDownload("1", page: URL(string: target))
        let updated = try XCTUnwrap(WorkshopSession.load(at: folder))
        XCTAssertEqual(updated.sourceID, "1")
        XCTAssertFalse(updated.editing)
        XCTAssertEqual(updated.composer, "change height")
        XCTAssertNil(model.workshopDownload)
        model.workshopDownload = (page, id, Date())
        model.finishWorkshopDownload("2", page: URL(string: page))
        XCTAssertEqual(try WorkshopSession.load(at: folder)?.sourceID, "1")
    }

    @MainActor func testImportKeepsLibraryCopySeparateFromOriginal() async throws {
        let model = LibraryViewModel(rootOverride: root.appendingPathComponent("library"))
        let project = root.appendingPathComponent("Input.3mf")
        try PrintMesh.write(ShapeDraft(kind: .tray).render([], selection: nil), title: "Tray", to: project)
        let original = try Data(contentsOf: project)
        let imported = try await model.attachWorkshopFile(project)
        XCTAssertNotEqual(project.path,model.fileURL(imported).path)
        XCTAssertEqual(try Data(contentsOf: model.fileURL(imported)),original)
        XCTAssertEqual(try Data(contentsOf: project),original)
        let second = try await model.attachWorkshopFile(project)
        XCTAssertEqual(imported.id, second.id)
        XCTAssertEqual(model.items.count,1)
    }

    func testFilesReadWithoutWritingSource() throws {
        let obj = root.appendingPathComponent("quad.obj"), stl = root.appendingPathComponent("tri.stl")
        let bytes = Data("v 0 0 0\nv 5 0 0\nv 5 5 0\nv 0 5 0\nf -4/1 -3/2 -2/3 -1/4\n".utf8)
        try bytes.write(to: obj)
        XCTAssertEqual(try WorkshopFiles.read(obj).first?.indices,[0,1,2,0,2,3])
        XCTAssertEqual(try Data(contentsOf: obj), bytes)
        try Data("v 1 2 3\nf 1 2 3".utf8).write(to: obj)
        XCTAssertThrowsError(try WorkshopFiles.read(obj))
        try Data("solid test\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendsolid".utf8).write(to: stl)
        XCTAssertEqual(try WorkshopFiles.read(stl).first?.indices,[0,1,2])
        let project = root.appendingPathComponent("new.3mf")
        try PrintMesh.write(ShapeDraft(kind: .tray).render([], selection: nil), title: "Tray", to: project)
        XCTAssertEqual(try WorkshopFiles.read(project).count,1)
    }

    func testOnlyProposeKnownPocketAndPreserveSelection() throws {
        var context = WorkshopPrompt.Context(title: "Empty", printerPreset: "", processPreset: "", materials: [],
             parts: 0, selected: nil, activeDraft: nil, process: nil, imported: false)
        let input = try WorkshopPrompt.input("this?", context: context, turns: [], search: false)
        XCTAssertFalse(input.contains("box"))
        let reply = #"{"message":"Fit","pocket":{"width":15.3,"depth":3.5}}"#
        XCTAssertThrowsError(try WorkshopReply.parse(reply, context: context))
        context = WorkshopPrompt.Context(title: "Attached", printerPreset: "", processPreset: "", materials: [],
             parts: 1, selected: "1", activeDraft: nil, process: nil, imported: true, pocketMM: [18.6,5.84])
        let plan = try XCTUnwrap(WorkshopReply.parse(reply, context: context).pocket)
        XCTAssertThrowsError(try WorkshopReply.parse(reply.replacingOccurrences(of: "3.5", with: "7.0"), context: context))
        XCTAssertThrowsError(try WorkshopReply.parse(reply.replacingOccurrences(of: #""pocket""#, with: #""settings":{"layer":0.2,"walls":2,"infill":12},"pocket""#), context: context))
        var session = WorkshopSession(title: "A", sourceID: "version1", pocket: plan)
        try session.write(to: root)
        let actual = try XCTUnwrap(WorkshopSession.load(at: root))
        XCTAssertEqual(actual.pocket?.depth,3.5)
        XCTAssertTrue(session.matchesDraft(actual))
        session.sourceID = "version2"
        XCTAssertFalse(session.matchesDraft(actual))
    }

    func testFusionOnlyConnectsToLoopback() {
        let local = FusionWorkshop.endpoint(nil)
        XCTAssertEqual(FusionWorkshop.endpoint("http://remote.example:5555/mcp"),local)
        XCTAssertEqual(FusionWorkshop.endpoint("http://localhost:3001").absoluteString,"http://127.0.0.1:3001/mcp")
    }
}
