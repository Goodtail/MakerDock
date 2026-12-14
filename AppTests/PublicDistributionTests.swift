import XCTest
@testable import PlateShelf

final class PublicDistributionTests: XCTestCase {
    @MainActor func testUpdateChannel() async throws {
        XCTAssertFalse(AppUpdates.shared.available)
        XCTAssertFalse(AppUpdates.enabled(identifier: "com.ninepiece.app.mac.makerdock.dev", isTesting: false))
        XCTAssertFalse(AppUpdates.enabled(identifier: "com.ninepiece.app.mac.makerdock", isTesting: true))
        #if !DEBUG
        XCTAssertTrue(AppUpdates.enabled(identifier: Bundle.main.bundleIdentifier, isTesting: false))
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(info["SUFeedURL"] as? String, "https://github.com/Goodtail/MakerDock/releases/latest/download/appcast.xml")
        let key = try XCTUnwrap(info["SUPublicEDKey"] as? String)
        XCTAssertEqual(Data(base64Encoded: key)?.count, 32)
        for flag in ["SUEnableAutomaticChecks", "SUAutomaticallyUpdate", "SURequireSignedFeed", "SUVerifyUpdateBeforeExtraction", "SURequireFeedBundleIdentifier"] {
            XCTAssertEqual(info[flag] as? Bool, true, flag)
        }
        XCTAssertEqual(info["SUSendProfileInfo"] as? Bool, false)
        #endif
    }

    @MainActor func testBuildSeparatesPublicAndDevelopmentIntegration() async throws {
        #if MAKERWORLD_INTEGRATION
        XCTAssertTrue(AppIdentity.makerWorldCaptureEnabled)
        #else
        XCTAssertFalse(AppIdentity.makerWorldCaptureEnabled)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryViewModel(rootOverride: root)
        let link = URL(string: "makerdock://open?url=https%3A%2F%2Fmakerworld.com%2Fexample.3mf")!
        await model.handle(link)
        XCTAssertEqual(model.errorMessage, L("integration.unavailable"))
        XCTAssertTrue(model.items.isEmpty)
        do {
            _ = try await model.receiveBrowserDownload(link, preferStored: true)
            XCTFail("Public builds must reject remote transfers before transport")
        } catch { XCTAssertEqual(error.localizedDescription, L("integration.unavailable")) }
        let browser = MakerWorldBrowser()
        let scripts = browser.webView.configuration.userContentController.userScripts
        XCTAssertEqual(scripts.count, 1, "Public builds install only user-gesture navigation support")
        XCTAssertTrue(scripts[0].source.contains("User-initiated navigation only"))
        XCTAssertFalse(scripts[0].source.contains("XMLHttpRequest"))
        XCTAssertFalse(scripts[0].source.contains("fetch("))
        let view = RecordingBrowserWebView()
        browser.webView = view
        model.showMakerWorld(URL(string: "https://makerworld.com/en/models/123-example")!)
        browser.start(model: model, location: model.browserRequest)
        XCTAssertEqual(view.requests.last, model.browserRequest?.url)
        XCTAssertEqual(model.filter, .makerWorld)
        XCTAssertTrue(browser.transferMessage.isEmpty)
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        let schemes = types?.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] } ?? []
        XCTAssertFalse(schemes.contains("bambustudioopen"))
        XCTAssertFalse(schemes.contains("bambustudio"))
        #endif
    }
}
