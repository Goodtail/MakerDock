import SwiftUI
import Sparkle

@MainActor
final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()
    private let controller: SPUStandardUpdaterController?
    @Published private(set) var canCheck = false
    @Published private(set) var checks = false
    @Published private(set) var downloads = false

    var available: Bool { controller != nil }

    static func enabled(identifier: String?, isTesting: Bool) -> Bool {
        #if DEBUG
        return false
        #else
        return identifier == "com.ninepiece.app.mac.makerdock" && !isTesting
        #endif
    }

    private init() {
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        guard Self.enabled(identifier: Bundle.main.bundleIdentifier, isTesting: testing) else {
            controller = nil
            return
        }
        let driver = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        controller = driver
        let updater = driver.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$downloads)
    }

    func check() { controller?.checkForUpdates(nil) }
    func setChecks(_ value: Bool) { controller?.updater.automaticallyChecksForUpdates = value }
    func setDownloads(_ value: Bool) { controller?.updater.automaticallyDownloadsUpdates = value }
}

struct UpdatePreferences: View {
    @ObservedObject var updates: AppUpdates
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("MakerDock " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                Spacer()
                Button(L("update.check")) { updates.check() }.disabled(!updates.canCheck)
            }
            Toggle(L("update.auto"), isOn: Binding(get: { updates.checks }, set: updates.setChecks))
            Toggle(L("update.download"), isOn: Binding(get: { updates.checks && updates.downloads }, set: updates.setDownloads))
                .disabled(!updates.checks)
            Text(L("update.note")).font(Design.caption).foregroundStyle(Design.secondary)
        }
    }
}
