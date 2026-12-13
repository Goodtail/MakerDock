import XCTest
import PlateShelfCore
@testable import PlateShelf

final class IntegrationTests: XCTestCase {
    var temp: URL!
    override func setUpWithError() throws { temp = FileManager.default.temporaryDirectory.appendingPathComponent("plateshelf-app-tests-" + UUID().uuidString); try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temp) }
    func fixture() throws -> URL {
        let bundle = Bundle(for: IntegrationTests.self)
        let source = try XCTUnwrap(bundle.url(forResource: "Fixture", withExtension: "3mf"))
        let copy = temp.appendingPathComponent("Fixture.3mf")
        if !FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.copyItem(at: source, to: copy) }
        return copy
    }
    @MainActor func testImportSaveReopenAndWorkingCopy() async throws {
        let root = temp.appendingPathComponent("Library")
        let vm = LibraryViewModel(rootOverride: root)
        let original = try fixture(), originalData = try Data(contentsOf: original)
        await vm.importFiles([original])
        XCTAssertNil(vm.errorMessage); XCTAssertEqual(vm.items.count, 1)
        let item = try XCTUnwrap(vm.items.first)
        await vm.saveMetadata(item, tags: "AMS, test, AMS", note: "remember this")
        let working = try vm.workingCopy(for: item)
        XCTAssertNotEqual(working, vm.fileURL(item))
        let attrs = try FileManager.default.attributesOfItem(atPath: working.path)
        XCTAssertNotEqual(((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o200, 0)
        try Data("edited working bytes".utf8).write(to: working)
        XCTAssertEqual(try Data(contentsOf: vm.fileURL(item)), originalData)
        XCTAssertEqual(try Data(contentsOf: original), originalData)
        XCTAssertEqual(try vm.workingCopy(for: item), working)
        XCTAssertEqual(try Data(contentsOf: working), Data("edited working bytes".utf8))
        let reopened = LibraryViewModel(rootOverride: root); await reopened.reload()
        XCTAssertEqual(reopened.items.first?.tags, ["AMS", "test"])
        XCTAssertEqual(reopened.items.first?.note, "remember this")
        await reopened.importFiles([original]); XCTAssertEqual(reopened.items.count, 1)
    }
    @MainActor func testInboxTransitionsDoNotClaimCompletion() async throws {
        let vm = LibraryViewModel(rootOverride: temp.appendingPathComponent("Library"))
        let source = try fixture(); await vm.importFiles([source])
        let item = try XCTUnwrap(vm.items.first), eventID = UUID().uuidString
        let inbox = temp.appendingPathComponent("Inbox"), event = inbox.appendingPathComponent(eventID)
        try FileManager.default.createDirectory(at: event, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: event.appendingPathComponent("print.3mf"))
        vm.preferences.archivePath = inbox.path
        func write(_ state: String, hash: String) throws {
            let manifest: [String: Any] = ["schema_version":1,"event_type":"studio_submission","event_id":eventID,"created_at":"2026-09-07T00:00:00Z","submission_state":state,"project_name":"fixture", "artifacts":[["role":"gcode_3mf","relative_path":"print.3mf","sha256":hash]]]
            try JSONSerialization.data(withJSONObject: manifest).write(to: event.appendingPathComponent("manifest.json"), options:.atomic)
        }
        try write("prepared", hash: item.id); await vm.scanStudioInbox()
        XCTAssertEqual(vm.items.first?.printRuns.count, 1)
        XCTAssertEqual(vm.items.first?.printRuns.first?.status, "prepared")
        try write("submitted", hash: item.id); await vm.scanStudioInbox()
        XCTAssertEqual(vm.items.first?.printRuns.count, 1)
        XCTAssertEqual(vm.items.first?.printRuns.first?.status, "submitted")
        XCTAssertEqual(vm.printedCount, 0)
        await vm.recordPrint(item, status: "completed", note: "manually verified")
        XCTAssertEqual(vm.printedCount, 1)
        try write("completed", hash: item.id); await vm.scanStudioInbox()
        XCTAssertEqual(vm.items.first?.printRuns.count, 2)
        XCTAssertTrue(vm.archiveStatus.contains("상태"))
        try write("submitted", hash: String(repeating: "0", count:64)); await vm.scanStudioInbox()
        XCTAssertEqual(vm.items.first?.printRuns.count, 2)
        XCTAssertTrue(vm.archiveStatus.contains("해시"))
    }
    @MainActor func testOldPreferencesDecodeAndSearch() async throws {
        let root=temp.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{\"folders\":[],\"studioPath\":\"/Applications/BambuStudio.app\",\"archivePath\":\"\",\"automaticScan\":false}".utf8).write(to: root.appendingPathComponent("preferences.json"))
        let vm=LibraryViewModel(rootOverride: root)
        XCTAssertNil(vm.errorMessage)
        await vm.importFiles([try fixture()])
        vm.search="Integration"; XCTAssertEqual(vm.visibleItems.count,1)
        vm.search="no match"; XCTAssertEqual(vm.visibleItems.count,0)
        vm.search=""; vm.filter = .printed; XCTAssertEqual(vm.visibleItems.count,0)
    }
    @MainActor func testConcurrentImportsQueueWithoutDroppingFiles() async throws {
        let vm = LibraryViewModel(rootOverride: temp.appendingPathComponent("Library"))
        let a = try fixture(), b = temp.appendingPathComponent("Second.3mf")
        try FileManager.default.copyItem(at: a, to: b)
        async let first: Void = vm.importFiles([a])
        async let second: Void = vm.importFiles([b])
        _ = await (first, second)
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.items.count, 1)
        XCTAssertEqual(Set(vm.items.first?.sourcePaths ?? []), Set([a.path, b.path]))
        XCTAssertFalse(vm.isWorking)
    }
    @MainActor func testSourceLinkPersistsAndRejectsDownloadAddress() async throws {
        let root = temp.appendingPathComponent("Library"), vm = LibraryViewModel(rootOverride: temp.appendingPathComponent("Library"))
        await vm.importFiles([try fixture()])
        let item = try XCTUnwrap(vm.items.first)
        try await vm.saveSource(item, page: "https://makerworld.com/en/models/123-example?utm_source=test", profile: "https://makerworld.com/en/models/123-example#profileId-456")
        let reopened = LibraryViewModel(rootOverride: root); await reopened.reload()
        XCTAssertEqual(reopened.items.first?.makerWorldSource?.pageURL, "https://makerworld.com/en/models/123-example")
        XCTAssertEqual(reopened.items.first?.makerWorldSource?.profileURL, "https://makerworld.com/en/models/123-example#profileId-456")
        do { try await vm.saveSource(item, page: "https://makerworld.com/assets/secret.3mf?token=secret", profile: ""); XCTFail("Asset URL must not become source link") } catch {}
        XCTAssertEqual(vm.items.first?.makerWorldSource?.profileURL, "https://makerworld.com/en/models/123-example#profileId-456")
    }
    @MainActor func testBrowserSnapshotKeepsProfileTotalsSeparateFromFile() async throws {
        let vm = LibraryViewModel(rootOverride: temp.appendingPathComponent("Library"))
        await vm.importFiles([try fixture()])
        let item = try XCTUnwrap(vm.items.first)
        let source = CapturedMakerWorldSource(pageURL: "https://makerworld.com/en/models/123-example", profileURL: "https://makerworld.com/en/models/123-example#profileId-456", capturedAt: Date(), title: "Observed model", profileTitle: "Observed profile", estimatedSeconds: 42_120, plateCount: 7, plates: nil)
        try await vm.applyCapturedSource(source, itemID: item.id)
        await vm.reload()
        XCTAssertEqual(vm.items.first?.makerWorldSource?.estimatedSeconds, 42_120)
        XCTAssertEqual(vm.items.first?.makerWorldSource?.plateCount, 7)
        XCTAssertNil(vm.items.first?.makerWorldSource?.plates)
        XCTAssertEqual(vm.items.first?.estimatedSeconds, 3_600)
        await vm.importFiles([try fixture()])
        XCTAssertEqual(vm.items.count, 1)
        XCTAssertEqual(vm.items.first?.makerWorldSource?.estimatedSeconds, 42_120)
    }
    @MainActor func testLegacyBulkImportRecoversOriginalFileChronology() async throws {
        let root = temp.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let oldDate = Date(timeIntervalSince1970: 1_700_000_000), recentDate = oldDate.addingTimeInterval(86_400)
        let oldFile = temp.appendingPathComponent("Old.3mf"), recentFile = temp.appendingPathComponent("Recent.3mf")
        for (file, date) in [(oldFile, oldDate), (recentFile, recentDate)] {
            try Data("date fixture".utf8).write(to: file)
            try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: file.path)
        }
        let oldID = String(repeating: "a", count: 64), recentID = String(repeating: "b", count: 64)
        // Bulk enumeration imported the old file last; that must not make it the newest download.
        let old = ShelfItem(id: oldID, title: "A old", filename: "Old.3mf", filePath: "Files/\(oldID).3mf", sourcePaths: [oldFile.path], importedAt: recentDate.addingTimeInterval(200), tags: ["keep"], favorite: true, note: "unchanged")
        let recent = ShelfItem(id: recentID, title: "Z recent", filename: "Recent.3mf", filePath: "Files/\(recentID).3mf", sourcePaths: [recentFile.path], importedAt: recentDate.addingTimeInterval(100))
        struct LegacyIndex: Encodable { let schemaVersion = 1; let items: [ShelfItem] }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(LegacyIndex(items: [old, recent])).write(to: root.appendingPathComponent("index.json"))
        let vm = LibraryViewModel(rootOverride: root); await vm.reload()
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.visibleItems.map(\.id), [recentID, oldID])
        vm.sort = .oldest; XCTAssertEqual(vm.visibleItems.map(\.id), [oldID, recentID])
        vm.sort = .name; XCTAssertEqual(vm.visibleItems.map(\.id), [oldID, recentID])
        let reopened = LibraryViewModel(rootOverride: root); await reopened.reload()
        XCTAssertEqual(reopened.visibleItems.map(\.id), [recentID, oldID])
        let preserved = try XCTUnwrap(reopened.items.first { $0.id == oldID })
        XCTAssertEqual(preserved.importedAt, old.importedAt)
        XCTAssertEqual(preserved.fileAddedAt, oldDate)
        XCTAssertTrue(preserved.favorite); XCTAssertEqual(preserved.tags, ["keep"]); XCTAssertEqual(preserved.note, "unchanged")
    }
}

extension IntegrationTests {
    @MainActor func testProjectRevisionsAndOriginalNames() async throws {
        let vm = LibraryViewModel(rootOverride: temp.appendingPathComponent("Library"))
        vm.preferences.projectsPath = temp.appendingPathComponent("Custom").path
        await vm.importFiles([try fixture()])
        var item = try XCTUnwrap(vm.items.first)
        item.filename = item.id + ".3mf"
        item.title = "Storage / Box"
        let url = try vm.workingCopy(for: item)
        XCTAssertEqual(url.lastPathComponent, "Storage - Box.3mf")
        XCTAssertEqual(vm.projectOrigin(url), item.projectFolder)
        try Data("edited".utf8).write(to: url)
        let new = try vm.workingCopy(for: item, fresh: true)
        XCTAssertNotEqual(url, new)
        XCTAssertEqual(try vm.workingCopy(for: item), new)
        XCTAssertEqual(try Data(contentsOf: url), Data("edited".utf8))
        XCTAssertEqual(try Data(contentsOf: new), try Data(contentsOf: vm.fileURL(item)))
    }
}

extension IntegrationTests {
    @MainActor func testBrowserMemory() throws {
        let vm = LibraryViewModel(rootOverride: temp)
        let workspace = MakerWorldWorkspace()
        workspace.restore(vm)
        let tab = workspace.add(in: .makerWorldCollections, request: nil, foreground: false)
        tab.browser.currentURL = URL(string: "https://makerworld.com/ko/models/123-box?token=private#profileId-42")!
        workspace.remember(tab)
        let workspace2 = MakerWorldWorkspace()
        workspace2.restore(vm)
        XCTAssertEqual(workspace2.history.first?.url.absoluteString, "https://makerworld.com/ko/models/123-box#profileId-42")
        XCTAssertEqual(workspace2.tabs.first?.pending, workspace2.history.first?.url)
        XCTAssertEqual(workspace2.tabs.first?.section, .makerWorldCollections)
        XCTAssertNil(BrowsingPage.safe(URL(string: "https://makerworld.com/ko/oauth/callback?code=123")!))
        XCTAssertNil(BrowsingPage.safe(URL(string: "https://example.org/ko/models/123")!))
    }
}

extension IntegrationTests {
    @MainActor func testMakerLabAndChrome() throws {
        XCTAssertTrue(MakerWorldBrowser.isMakerLab(URL(string: "https://makerworld.com/ko/makerlab/makeMySign/edit/99254184?from=model_page")))
        XCTAssertEqual(MakerWorldBrowser.modelDownloadName("Sign", mime: nil, makerLab: true), "Sign.3mf")
        XCTAssertEqual(MakerWorldBrowser.modelDownloadName("Sign.stl", mime: nil, makerLab: true), "Sign.stl")
        XCTAssertNil(MakerWorldBrowser.modelDownloadName("p.png", mime: "image/png", makerLab: true))
        let link = "makerdock://chrome?url=https%3A%2F%2Fmakerworld.bblmw.com%2Fa.3mf"
        XCTAssertThrowsError(try MakerWorldBrowserPolicy.chromeLink(URL(string: link)!))
        let full = link + "&source=https%3A%2F%2Fmakerworld.com%2Fko%2Fmodels%2F123-example"
        XCTAssertEqual(try MakerWorldBrowserPolicy.chromeLink(URL(string: full)!).host, "open")
        XCTAssertThrowsError(try MakerWorldBrowserPolicy.chromeLink(URL(string: full + "&action=import")!))
    }
}

extension IntegrationTests {
    @MainActor func testVersionFilteringAndLegacyLineage() {
        let vm = LibraryViewModel(rootOverride: temp)
        let original = ShelfItem(id: "original", title: "Lid", filename: "lid.3mf", filePath: "Files/lid.3mf", designer: "A")
        let copy = ShelfItem(id: "copy", title: "Edited", filename: "edited.3mf", filePath: "Files/copy.3mf", sourcePaths: [temp.appendingPathComponent("WorkingCopies/original/edited.3mf").path])
        let other = ShelfItem(id: "other", title: "Lid", filename: "lid.3mf", filePath: "Files/other.3mf", designer: "B")
        vm.items = [original,copy,other]
        vm.selectionID = original.id
        XCTAssertEqual(vm.projects.rows.count, 2)
        XCTAssertEqual(vm.projects.versions[original.id]?.count, 2)
        vm.selectionMode = true
        XCTAssertEqual(vm.projects.rows.count, 3)
        vm.selectionMode = false
        vm.search = "Edited"
        XCTAssertEqual(vm.projects.rows.map(\.id), [copy.id])
    }

    func testSuggestedFileName() {
        let hash = String(repeating: "b", count: 64) + ".3mf"
        XCTAssertEqual(MakerWorldLinkPolicy.preferredName(hash, "Gridfinity.3mf"), "Gridfinity.3mf")
        XCTAssertEqual(MakerWorldLinkPolicy.preferredName("A.3mf", "B.3mf"), "A.3mf")
        XCTAssertEqual(MakerWorldLinkPolicy.preferredName(hash, "../x.3mf"), hash)
    }
}
