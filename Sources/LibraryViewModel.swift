import AppKit
import Combine
import CryptoKit
import PlateShelfCore
import SwiftUI
import UniformTypeIdentifiers

typealias ShelfItem = PlateShelfCore.LibraryItem

struct ShelfPreferences: Codable {
    var chromeEnabled = false
    var projectsPath = ""
    var folders: [String] = []
    var studioPath = "/Applications/BambuStudio.app"
    var archivePath = ""
    var automaticScan = true
    var folderBookmarks: [String: Data] = [:]
    var completedMoveMode = "source"
    var completedFolder = ""
    var printerPreset = ""
    var printerProcess = ""
    var printerSetupInitialized = false
    enum CodingKeys: String, CodingKey { case chromeEnabled, projectsPath, folders, studioPath, archivePath, automaticScan, folderBookmarks, completedMoveMode, completedFolder, printerPreset, printerProcess, printerSetupInitialized }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chromeEnabled = try c.decodeIfPresent(Bool.self, forKey: .chromeEnabled) ?? false
        projectsPath = try c.decodeIfPresent(String.self, forKey: .projectsPath) ?? ""
        folders = try c.decodeIfPresent([String].self, forKey: .folders) ?? []
        studioPath = try c.decodeIfPresent(String.self, forKey: .studioPath) ?? "/Applications/BambuStudio.app"
        archivePath = try c.decodeIfPresent(String.self, forKey: .archivePath) ?? ""
        automaticScan = try c.decodeIfPresent(Bool.self, forKey: .automaticScan) ?? true
        folderBookmarks = try c.decodeIfPresent([String: Data].self, forKey: .folderBookmarks) ?? [:]
        completedMoveMode = try c.decodeIfPresent(String.self, forKey: .completedMoveMode) ?? "source"
        completedFolder = try c.decodeIfPresent(String.self, forKey: .completedFolder) ?? ""
        printerPreset = try c.decodeIfPresent(String.self, forKey: .printerPreset) ?? ""
        printerProcess = try c.decodeIfPresent(String.self, forKey: .printerProcess) ?? ""
        printerSetupInitialized = try c.decodeIfPresent(Bool.self, forKey: .printerSetupInitialized) ?? false
    }
}
enum ShelfFilter: Hashable {
    case makerWorld, makerWorldCollections, workshop, queue, all, favorites, printed, unprinted, duplicates, uncategorized, trash, category(String), tag(String)
    var isBrowser: Bool { self == .makerWorld || self == .makerWorldCollections }
    var title: String {
        switch self {
        case .makerWorldCollections: return L("browser.myCollections")
        case .makerWorld: return "MakerWorld"
        case .workshop: return L("workshop.title")
        case .queue: return L("queue.title")
        case .all: return L("library.title")
        case .favorites: return L("filter.favorites")
        case .printed: return L("filter.printed")
        case .unprinted: return L("filter.unprinted")
        case .duplicates: return L("filter.duplicates")
        case .uncategorized: return L("미분류")
        case .trash: return L("휴지통")
        case .category: return L("분류")
        case .tag(let tag): return tag
        }
    }
}
enum ShelfSort: CaseIterable {
    case recent, oldest, name, shortest, longest
    var title: String {
        switch self {
        case .recent: return L("sort.recent")
        case .oldest: return L("sort.oldest")
        case .name: return L("sort.name")
        case .shortest: return L("sort.shortest")
        case .longest: return L("sort.longest")
        }
    }
    func precedes(_ lhs: ShelfItem, _ rhs: ShelfItem, estimate: (ShelfItem) -> Double? = { $0.preferredEstimate?.seconds }) -> Bool {
        let left = lhs.fileAddedAt ?? lhs.importedAt, right = rhs.fileAddedAt ?? rhs.importedAt
        switch self {
        case .recent: return left == right ? lhs.id > rhs.id : left > right
        case .oldest: return left == right ? lhs.id < rhs.id : left < right
        case .shortest, .longest:
            let a = PrintQueuePlan.duration(estimate(lhs)), b = PrintQueuePlan.duration(estimate(rhs))
            if a != b {
                guard let a else { return false }
                guard let b else { return true }
                return self == .shortest ? a < b : a > b
            }
            let comparison = lhs.title.localizedStandardCompare(rhs.title)
            return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
        case .name:
            let comparison = lhs.title.localizedStandardCompare(rhs.title)
            return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
        }
    }
}
@MainActor
final class LibraryViewModel: ObservableObject {
    @Published var items: [ShelfItem] = []
    @Published var printQueue: [PrintQueueEntry] = []
    @Published var trashedItems: [ShelfItem] = []
    @Published var categories: [LibraryCategory] = []
    @Published var categoryEditor: CategoryEditRequest?
    @Published var lastTrashedID: String?
    @Published var selectionID: String?
    @Published var selectionMode = false
    @Published var selectedIDs: Set<String> = []
    @Published var isBatchWorking = false
    @Published var filter: ShelfFilter = .all
    @Published var search = ""
    @Published var isBusy = false
    @Published var isScanning = false
    @Published var fusionOpeningID: String?
    @Published var fusionSelection: FusionSelection?
    var fusionTask: Task<Void, Never>?
    let fusionExporter = FusionMeshExporter()
    var isWorking: Bool { isBusy || isScanning || isBatchWorking }
    private var grantedURLs: [URL] = []
    @Published var errorMessage: String?
    @Published var statusMessage = ""
    @Published var workshop: WorkshopProject?
    var workshopDownload: (page: String, chat: UUID, created: Date)?
    func finishWorkshopDownload(_ id: String, page: URL?) {
        guard let request = workshopDownload, let page,
              Date().timeIntervalSince(request.created) < 600, let live = workshop, live.id == request.chat,
              let key = MakerWorldBrowserPolicy.modelKey(page.absoluteString),
              key == MakerWorldBrowserPolicy.modelKey(request.page),
              let item = items.first(where: { $0.id == id }), !item.isTrashed, !item.hasGCode else { return }
        if let profile = MakerWorldBrowserPolicy.profileKey(request.page) {
            let evidence = [MakerWorldBrowserPolicy.profileKey(page.absoluteString),
                            MakerWorldBrowserPolicy.profileKey(item.makerWorldSource?.profileURL)].compactMap { $0 }
            guard !evidence.isEmpty, evidence.allSatisfy({ $0 == profile }) else { return }
        }
        guard let folder = live.directory, var record = try? WorkshopSession.load(at: folder) else { return }
        record.sourceID = id
        record.editing = false
        record.settings = nil
        record.pocket = nil
        record.fusionDrafts = nil
        record.surface = nil
        record.selected = nil
        record.target = nil
        record.modeling = true
        record.composer = WorkshopFiles.withoutLinks(record.composer).trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try record.write(to: folder)
            workshop = WorkshopProject(source: item, directory: folder)
            workshopDownload = nil
            filter = .workshop
            refreshChats()
        } catch { errorMessage = error.localizedDescription }
    }
    @Published var chats: [WorkshopEntry] = []
    var chatRefresh: Task<Void, Never>?
    @Published var groupVersions = true
    @Published var preferences = ShelfPreferences()
    @Published var showSettings = false
    @Published var settingsPage: SettingsView.Page = .general
    func openSettings(_ page: SettingsView.Page) {
        settingsPage = page
        showSettings = true
    }
    @Published var listMode = false
    @Published var sort: ShelfSort = .recent
    @Published var archiveStatus = ""
    @Published var browserRequest: BrowserLocation?
    @Published var browserReloadRequest = 0
    @Published var printerCatalog: StudioPresetCatalog?
    @Published var estimateConfiguration: StudioEstimateConfiguration? {
        didSet {
            if oldValue?.key != estimateConfiguration?.key {
                pendingEstimateRequests.removeAll(); pendingEstimateIDs = []; estimateErrors = [:]
                scheduleQueueEstimates()
            }
        }
    }
    @Published var calculatedEstimates: [StudioEstimateRecord] = []
    @Published var calculatingItemID: String?
    @Published var pendingEstimateIDs: [String] = []
    @Published var estimateErrors: [String: String] = [:]
    var pendingEstimateRequests: [EstimateRequest] = []
    var failedEstimateKeys = Set<String>()
    var activeEstimateKey: String?
    var estimateRunnerOverride: ((ShelfItem, URL, URL, StudioEstimateConfiguration) async throws -> StudioEstimateRecord)?
    var estimateTask: Task<Void, Never>?
    let estimateService = StudioEstimateService()
    private var terminationObserver: AnyCancellable?
    let printerMonitor: PrinterMonitor
    private var printerObserver: AnyCancellable?
    let rootURL: URL
    var repository: LibraryRepository?
    private var linkService: MakerWorldLinkService
    private var started = false
    private var identityUpgradeEnabled = false
    private var watchTimer: Timer?
    private var fileSignatures: [String: String] = [:]
    var archiveSignatures: [String: String] = [:]
    var isReadingInbox = false
    private var workWaiters: [CheckedContinuation<Void, Never>] = []

    init(rootOverride: URL? = nil, linkServiceOverride: MakerWorldLinkService? = nil) {
        let args = ProcessInfo.processInfo.arguments
        var usesDefaultRoot = false
        if let rootOverride {
            rootURL = rootOverride
        } else if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil {
            rootURL = FileManager.default.temporaryDirectory.appendingPathComponent("PlateShelf-TestHost-\(ProcessInfo.processInfo.processIdentifier)")
        } else if let index = args.firstIndex(of: "--library-root"), args.indices.contains(index + 1) {
            rootURL = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        } else {
            usesDefaultRoot = true
            rootURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.ninepiece.app.mac.makerdock.dev")
        }
        printerMonitor = PrinterMonitor(root: rootURL)
        linkService = linkServiceOverride ?? MakerWorldLinkService(cacheDirectory: rootURL.appendingPathComponent("Downloads"))
        identityUpgradeEnabled = usesDefaultRoot
        do {
            if usesDefaultRoot, let identifier = Bundle.main.bundleIdentifier {
                try AppIdentity.prepareUpgrade(root: rootURL, identifier: identifier)
            }
            repository = try LibraryRepository(rootURL: rootURL)
            let prefs = rootURL.appendingPathComponent("preferences.json")
            if FileManager.default.fileExists(atPath: prefs.path) { preferences = try JSONDecoder().decode(ShelfPreferences.self, from: Data(contentsOf: prefs)) }
            else if rootOverride == nil {
                let isDevelopment = Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true
                let studioName = isDevelopment ? "PlateShelfStudio-dev.app" : "PlateShelfStudio.app"
                let studioIdentifier = "com.ninepiece.app.mac.plateshelfstudio" + (isDevelopment ? ".dev" : "")
                let candidates = [Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(studioName), URL(fileURLWithPath: "/Applications/" + studioName)]
                if let fork = candidates.first(where: { Bundle(url: $0)?.bundleIdentifier == studioIdentifier }) { preferences.studioPath = fork.path }
            }
            if usesDefaultRoot, preferences.projectsPath.isEmpty {
                let name = Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true ? "MakerDock-dev" : "MakerDock"
                preferences.projectsPath = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent(name).path
            }
            if preferences.archivePath.isEmpty { preferences.archivePath = rootURL.appendingPathComponent("StudioInbox").path }
            if let data = try? Data(contentsOf: rootURL.appendingPathComponent("estimates.json")), data.count <= 32 * 1_024 * 1_024 {
                calculatedEstimates = (try? JSONDecoder().decode([StudioEstimateRecord].self, from: data)) ?? []
            }
        } catch { errorMessage = error.localizedDescription }
        terminationObserver = NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification).sink { [weak self] _ in
            self?.estimateTask?.cancel(); self?.estimateService.stop()
            self?.fusionTask?.cancel(); self?.fusionExporter.stop()
            self?.printerMonitor.stop()
        }
        printerObserver = printerMonitor.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
    var selected: ShelfItem? { visibleItems.first { $0.id == selectionID } }
    var filterTitle: String {
        if case .category(let id) = filter { return categories.first { $0.id == id }?.name ?? L("분류") }
        return filter.title
    }
    func categoryName(_ item: ShelfItem) -> String { categories.first { $0.id == item.categoryID }?.name ?? L("미분류") }
    var allTags: [String] { Array(Set(items.flatMap(\.tags))).sorted() }
    func copyCount(_ item: ShelfItem) -> Int { item.sourcePaths.filter { !$0.hasPrefix(rootURL.path + "/") && projectOrigin(URL(fileURLWithPath: $0)) == nil }.count }
    var duplicateCount: Int { items.reduce(0) { $0 + max(0, copyCount($1) - 1) } }
    var printedCount: Int { items.filter(isPrinted).count }
    func isPrinted(_ item: ShelfItem) -> Bool { item.printRuns.contains { $0.status == "completed" } }
    var visibleItems: [ShelfItem] {
        (filter == .trash ? trashedItems : items).filter { item in
            let matches: Bool
            switch filter {
            case .all, .makerWorld, .makerWorldCollections, .workshop, .trash: matches = true
            case .queue: matches = printQueue.contains { $0.id == item.id }
            case .uncategorized: matches = item.categoryID == nil
            case .category(let id): matches = item.categoryID == id
            case .favorites: matches = item.favorite
            case .printed: matches = isPrinted(item)
            case .unprinted: matches = !isPrinted(item)
            case .duplicates: matches = copyCount(item) > 1
            case .tag(let tag): matches = item.tags.contains(tag)
            }
            let text = [item.title, item.filename, item.designer ?? "", item.profileTitle ?? "", item.note, categoryName(item), item.tags.joined(separator: " "), item.materials.joined(separator: " ")].joined(separator: " ")
            return matches && (search.isEmpty || text.localizedStandardContains(search))
        }.sorted { sort.precedes($0, $1, estimate: { displayedEstimate($0)?.seconds }) }
    }
    func start() async {
        guard !started, repository != nil else { return }; started = true
        if identityUpgradeEnabled, !preferences.printerSetupInitialized {
            preferences.printerSetupInitialized = true
            configurePrinter(importFromStudio: true)
        } else if !preferences.printerPreset.isEmpty { configurePrinter() }
        do { try await repository?.recoverSavedGCodeTimes(); try await repository?.recoverFilaments() } catch { errorMessage = error.localizedDescription }
        if identityUpgradeEnabled, let error = await AppIdentity.migrateLegacyLinks() { errorMessage = error }
        for data in preferences.folderBookmarks.values {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale), url.startAccessingSecurityScopedResource() { grantedURLs.append(url) }
        }
        await reload()
        printerMonitor.start(studioPath: preferences.studioPath)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--import-folder"), args.indices.contains(i + 1) {
            let path = args[i + 1]
            if !preferences.folders.contains(path) { preferences.folders.append(path); savePreferences() }
        }
        await refresh()
        watchTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.preferences.automaticScan else { return }
                await self.refresh(quiet: true)
            }
        }
    }
    func reload() async {
        guard let repository else { return }
        do { try await repository.backfillFileAddedDates() }
        catch { errorMessage = error.localizedDescription }
        let all = await repository.items(includeTrashed: true)
        items = all.filter { !$0.isTrashed }; trashedItems = all.filter(\.isTrashed)
        categories = await repository.categories()
        printQueue = await repository.printQueue()
        if let boundID = printerMonitor.session?.itemID, !printQueue.contains(where: { $0.id == boundID }) {
            printerMonitor.markRecorded(itemID: boundID)
        }
        scheduleQueueEstimates()
        if case .category(let id) = filter, !categories.contains(where: { $0.id == id }) { filter = .uncategorized }
        syncSelection()
        if let lastTrashedID, !trashedItems.contains(where: { $0.id == lastTrashedID }) { self.lastTrashedID = nil }
    }
    func syncSelection() {
        if filter == .queue { selectionID = nil; return }
        pruneSelection()
        guard !filter.isBrowser else { return }
        if !visibleItems.contains(where: { $0.id == selectionID }) { selectionID = visibleItems.first?.id }
    }
    func fileURL(_ item: ShelfItem) -> URL { rootURL.appendingPathComponent(item.filePath) }
    func imageURL(_ item: ShelfItem, plate: PlateRecord? = nil) -> URL? {
        (plate?.thumbnailPath ?? item.thumbnailPath).map { rootURL.appendingPathComponent($0) }
    }
    func chooseFiles() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "3mf") ?? .data]; panel.prompt = L("import.action")
        if panel.runModal() == .OK { Task { await importFiles(panel.urls) } }
    }
    func chooseFolder() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.prompt = L("folder.watch")
        if panel.runModal() == .OK, let url = panel.url {
            if !preferences.folders.contains(url.path) { preferences.folders.append(url.path) }
            if url.startAccessingSecurityScopedResource() { grantedURLs.append(url) }
            preferences.folderBookmarks[url.path] = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            savePreferences()
            Task { await refresh() }
        }
    }
    func importFiles(_ urls: [URL], quiet: Bool = false) async {
        guard repository != nil, !urls.isEmpty else { return }
        await acquireWork(); defer { releaseWork() }
        _ = await importFilesUnlocked(urls, quiet: quiet)
    }
    func acquireWork() async {
        if isBusy { await withCheckedContinuation { workWaiters.append($0) } }
        isBusy = true
    }
    func releaseWork() {
        if workWaiters.isEmpty { isBusy = false }
        else { workWaiters.removeFirst().resume() }
    }
    private func importFilesUnlocked(_ urls: [URL], quiet: Bool) async -> Bool {
        guard let repository else { return false }
        var added = 0, reused = 0; var errors: [String] = []
        for url in urls {
            statusMessage = String(format: L("import.progress"), url.lastPathComponent)
            do {
                let result = try await repository.importFile(at: url, restoreTrashed: !isScanning, projectOrigin: projectOrigin(url))
                if result.item.isTrashed { continue }
                if result.isDuplicate { reused += 1 } else { added += 1 }
                if urls.count == 1 && !quiet && !isScanning { selectionID = result.item.id }
            } catch { errors.append(url.lastPathComponent + ": " + error.localizedDescription) }
        }
        await reload()
        if !quiet || !urls.isEmpty { statusMessage = String(format: L("import.result"), added, reused) }
        if !errors.isEmpty { errorMessage = errors.prefix(4).joined(separator: "\n") }
        return errors.isEmpty
    }
    func refresh(quiet: Bool = false) async {
        guard !isWorking else { return }
        await acquireWork()
        isScanning = true
        defer { isScanning = false; releaseWork() }
        if !quiet { statusMessage = L("folder.scanning") }
        let folders = Set(preferences.folders + [rootURL.appendingPathComponent("WorkingCopies").path] + (preferences.projectsPath.isEmpty ? [] : [preferences.projectsPath])), previous = fileSignatures
        let projectPath = preferences.projectsPath
        let scan = await Task.detached(priority: .utility) { () -> ([URL], [String: String]) in
            var urls: [URL] = [], signatures: [String: String] = [:]
            var visited = Set<String>()
            for path in folders {
                guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                while let url = en.nextObject() as? URL {
                    if path == projectPath, url.deletingLastPathComponent().path == path, !url.lastPathComponent.contains(" ◆ ") {
                        en.skipDescendants()
                        continue
                    }
                    guard url.pathExtension.lowercased() == "3mf", let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]), v.isRegularFile == true, v.isSymbolicLink != true else { continue }
                    guard visited.insert(url.path).inserted else { continue }
                    let sig = "\(v.fileSize ?? 0):\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)"
                    signatures[url.path] = sig
                    if previous[url.path] != sig { urls.append(url) }
                }
            }
            return (urls, signatures)
        }.value
        let successful = scan.0.isEmpty ? true : await importFilesUnlocked(scan.0, quiet: quiet)
        if successful { fileSignatures = scan.1 }
        await scanStudioInbox(duringRefresh: true)
        if !quiet && scan.0.isEmpty { statusMessage = L("refresh.done") }
    }
    func saveMetadata(_ item: ShelfItem, tags: String, note: String) async {
        guard let repository else { return }
        let parsed = Array(Set(tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        do { try await repository.updateTagsAndNote(id: item.id, tags: parsed, note: note); await reload(); statusMessage = L("saved") }
        catch { errorMessage = error.localizedDescription }
    }
    @discardableResult func trash(_ item: ShelfItem) async -> Bool {
        guard let repository else { return false }
        await acquireWork(); defer { releaseWork() }
        do {
            try await repository.trash(itemID: item.id)
            lastTrashedID = item.id
            await reload()
            statusMessage = L("휴지통으로 이동했습니다. 외부 원본 파일은 유지됩니다.")
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }
    @discardableResult func restore(_ itemID: String) async -> Bool {
        guard let repository else { return false }
        await acquireWork(); defer { releaseWork() }
        do {
            try await repository.restore(itemID: itemID)
            await reload()
            statusMessage = L("모델과 분류·메모·출력 기록을 복원했습니다.")
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }
    @discardableResult func assignCategory(_ item: ShelfItem, categoryID: String?) async -> Bool {
        guard let repository else { return false }
        do {
            try await repository.assignCategory(itemID: item.id, categoryID: categoryID)
            await reload(); statusMessage = L("분류를 변경했습니다.")
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }
    func saveCategory(_ request: CategoryEditRequest, name: String) async throws {
        guard let repository else { throw LibraryError.itemNotFound }
        let category = try await repository.saveCategory(id: request.categoryID, name: name, assigningTo: request.itemID)
        await reload()
        if request.itemID == nil { filter = .category(category.id); selectionID = visibleItems.first?.id }
        statusMessage = L("분류를 저장했습니다.")
    }
    func deleteCategory(_ category: LibraryCategory) async {
        guard let repository else { return }
        do {
            try await repository.deleteCategory(id: category.id)
            await reload(); statusMessage = L("분류를 삭제했습니다. 모델은 미분류에 남아 있습니다.")
        } catch { errorMessage = error.localizedDescription }
    }
    func toggleFavorite(_ item: ShelfItem) {
        Task {
            do { try await repository?.toggleFavorite(id: item.id); await reload() }
            catch { errorMessage = error.localizedDescription }
        }
    }
    @discardableResult func recordPrint(_ item: ShelfItem, status: String, note: String, moveFiles: Bool = false,
                                       sourceURL: URL? = nil, directoryURL: URL? = nil, durationSeconds: Double? = nil, durationSource: String? = nil, filaments: [FilamentRecord]? = nil, startedAt: Date? = nil, completedAt: Date? = nil) async -> Bool {
        await acquireWork(); defer { releaseWork() }
        guard let repository else { errorMessage = L("library.unavailable"); return false }
        let start = startedAt ?? queueEntry(item)?.startedAt
        let end = completedAt ?? Date()
        let useElapsed = start != nil && !["manual", "elapsed", "printer"].contains(durationSource ?? "")
        let seconds = useElapsed ? end.timeIntervalSince(start!) : durationSeconds
        let timeSource = useElapsed ? "elapsed" : durationSource
        do {
            if status == "completed", moveFiles {
                _ = try await repository.completePrint(itemID: item.id, note: note, sourceURL: sourceURL, directoryURL: directoryURL, durationSeconds: seconds, durationSource: timeSource, filaments: filaments, startedAt: start, completedAt: end)
            } else {
                try await repository.appendRun(itemID: item.id, run: PrintRun(date: end, status: status, source: "manual", note: note, durationSeconds: seconds, durationSource: timeSource, filaments: filaments, startedAt: start, completedAt: end))
            }
            await reload()
            printerMonitor.markRecorded(itemID: item.id)
            statusMessage = status == "completed" && moveFiles ? L("출력 완료로 표시하고 파일을 이동했습니다.") : L("history.saved")
            return true
        }
        catch { errorMessage = error.localizedDescription; return false }
    }
    func printSources(_ item: ShelfItem) -> [URL] {
        item.sourcePaths.compactMap { path in
            guard !path.hasPrefix(rootURL.path + "/"), preferences.projectsPath.isEmpty || !path.hasPrefix(preferences.projectsPath + "/") else { return nil }
            let url = URL(fileURLWithPath: path)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return url
        }
    }
    func printDestination(for source: URL?) -> URL {
        guard let source else { return rootURL.appendingPathComponent("Files/Printed", isDirectory: true) }
        if preferences.completedMoveMode == "custom", !preferences.completedFolder.isEmpty {
            return URL(fileURLWithPath: preferences.completedFolder, isDirectory: true)
        }
        let parent = source.deletingLastPathComponent()
        return parent.lastPathComponent == "출력 완료" ? parent : parent.appendingPathComponent("출력 완료", isDirectory: true)
    }
    @discardableResult func selectCompletedFolder() -> URL? {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.title = L("출력 완료 파일을 모을 폴더"); panel.prompt = L("이 폴더로 이동")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        if url.startAccessingSecurityScopedResource() { grantedURLs.append(url) }
        preferences.folderBookmarks[url.path] = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        preferences.completedFolder = url.path; preferences.completedMoveMode = "custom"; savePreferences()
        return url
    }
    func workingCopy(for item: ShelfItem, fresh: Bool = false) throws -> URL {
        if !preferences.projectsPath.isEmpty { return try projectCopy(item, fresh: fresh) }
        let base = rootURL.appendingPathComponent("WorkingCopies").appendingPathComponent(item.id)
        // Keep edited copies intact. A fresh download opens a clean, separate Studio project.
        let pointer = base.appendingPathComponent("active-copy.txt")
        let previous = (try? String(contentsOf: pointer, encoding: .utf8)) ?? ""
        let validPrevious = previous.hasPrefix("Fresh-") && UUID(uuidString: String(previous.dropFirst(6))) != nil
        let component = fresh ? "Fresh-" + UUID().uuidString : (validPrevious ? previous : "")
        let folder = component.isEmpty ? base : base.appendingPathComponent(component)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let working = folder.appendingPathComponent(URL(fileURLWithPath: item.filename).lastPathComponent)
        if !FileManager.default.fileExists(atPath: working.path) {
            try FileManager.default.copyItem(at: fileURL(item), to: working)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: working.path)
        }
        if fresh { try component.write(to: pointer, atomically: true, encoding: .utf8) }
        return working
    }
    func openInStudio(_ item: ShelfItem, fresh: Bool = false) {
        do {
            let studioURL = URL(fileURLWithPath: preferences.studioPath)
            guard FileManager.default.fileExists(atPath: studioURL.path) else { throw ShelfError.message(L("studio.missing")) }
            let working = try workingCopy(for: item, fresh: fresh)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.allowsRunningApplicationSubstitution = false
            let isShelfStudio = Bundle(url: studioURL)?.bundleIdentifier?.hasPrefix("com.ninepiece.app.mac.plateshelfstudio") == true
            if isShelfStudio {
                try FileManager.default.createDirectory(at: URL(fileURLWithPath: preferences.archivePath), withIntermediateDirectories: true)
                configuration.environment = ["PLATESHELF_ARCHIVE_DIR": preferences.archivePath,
                                             "PLATESHELF_CACHE_DIR": rootURL.appendingPathComponent("StudioCache").path]
                // The fork accepts file paths on its command line. A fresh process also ensures
                // the archive environment is applied without disturbing an already edited project.
                configuration.arguments = [working.path]
                configuration.createsNewApplicationInstance = true
            }
            let completion: @Sendable (NSRunningApplication?, Error?) -> Void = { [weak self] _, error in
                Task { @MainActor in
                    if let error { self?.errorMessage = error.localizedDescription }
                    else { self?.statusMessage = L("studio.opened") }
                }
            }
            if isShelfStudio {
                NSWorkspace.shared.openApplication(at: studioURL, configuration: configuration, completionHandler: completion)
            } else {
                NSWorkspace.shared.open([working], withApplicationAt: studioURL, configuration: configuration, completionHandler: completion)
            }
        } catch { errorMessage = error.localizedDescription }
    }
    func reveal(_ item: ShelfItem) {
        do { NSWorkspace.shared.activateFileViewerSelecting([try item.isTrashed ? fileURL(item) : workingCopy(for: item)]) }
        catch { errorMessage = error.localizedDescription }
    }
    func openSource(_ item: ShelfItem) {
        if let source = item.makerWorldSource, let url = URL(string: source.pageURL) { showMakerWorld(url); return }
        // Internal model IDs are not public page IDs. Search avoids fabricating a page URL.
        var parts = URLComponents(string: MakerWorldBrowserPolicy.home.absoluteString + "/search/models")!
        parts.queryItems = [URLQueryItem(name: "keyword", value: item.title)]
        if let url = parts.url { showMakerWorld(url) }
    }
    func showMakerWorld(_ url: URL) {
        guard MakerWorldBrowserPolicy.isMakerWorld(url) else { return }
        browserRequest = BrowserLocation(url: url, opensNewTab: true)
        filter = .makerWorld
    }
    func showMyCollections() {
        browserRequest = BrowserLocation(url: MakerWorldBrowserPolicy.home, opensMyCollections: true)
        filter = .makerWorldCollections
    }
    func selectFilter(_ selection: ShelfFilter) {
        switch selection {
        case .workshop: resumeWorkshop()
        case .makerWorld, .makerWorldCollections:
            let returning = filter != selection
            browserRequest = BrowserLocation(url: MakerWorldBrowserPolicy.home,
                                             opensMyCollections: selection == .makerWorldCollections,
                                             restoresSession: returning)
            filter = selection
        default: filter = selection
        }
    }
    func showLibraryItem(_ id: String) { filter = .all; search = ""; selectionID = id }
    func savedProfile(_ profileURL: String?) -> ShelfItem? {
        guard let key = MakerWorldBrowserPolicy.profileKey(profileURL) else { return nil }
        return items.filter { MakerWorldBrowserPolicy.profileKey($0.makerWorldSource?.profileURL) == key }
            .sorted { ($0.makerWorldSource?.capturedAt ?? $0.importedAt) > ($1.makerWorldSource?.capturedAt ?? $1.importedAt) }.first
    }
    func receiveBrowserDownload(_ url: URL, preferStored: Bool, forceDownload: Bool = false) async throws -> BrowserImportResult {
        guard AppIdentity.makerWorldCaptureEnabled else { throw ShelfError.message(L("integration.unavailable")) }
        return try await importBrowserTransfer(url, preferStored: preferStored, forceDownload: forceDownload)
    }
    // Called only for a navigation initiated inside our trusted MakerWorld web view.
    // This saves the file the user requested, without enabling injected page scraping.
    func receiveNativeBrowserDownload(_ url: URL, preferStored: Bool = true, forceDownload: Bool = false) async throws -> BrowserImportResult {
        try await importBrowserTransfer(url, preferStored: preferStored, forceDownload: forceDownload)
    }
    private func importBrowserTransfer(_ url: URL, preferStored: Bool, forceDownload: Bool) async throws -> BrowserImportResult {
        await acquireWork(); defer { releaseWork() }
        let parsed = try MakerWorldLinkPolicy.parse(url)
        let cachedID = preferStored && !forceDownload ? await linkService.cachedContentHash(for: url) : nil
        if preferStored, !forceDownload,
           let stored = savedProfile(parsed.provenance?.profileURL) ?? items.first(where: { $0.id == cachedID }) {
            let original = fileURL(stored)
            // Reuse only an intact archived file, never a same-name or different-profile guess.
            let actual = await Task.detached { try? MakerWorldLinkPolicy.fileSHA256(original).hash }.value
            if actual == stored.id {
                if let source = parsed.provenance { try await applyCapturedSource(source, itemID: stored.id); await reload() }
                selectionID = stored.id
                _ = try workingCopy(for: stored)
                if parsed.openStudio { openInStudio(stored) }
                return BrowserImportResult(itemID: stored.id, name: stored.title, usedLibrary: true, openedStudio: parsed.openStudio)
            }
        }
        statusMessage = L("link.resolving")
        let result = try await linkService.resolve(url, forceDownload: forceDownload)
        guard let repository else { throw ShelfError.message(L("library.unavailable")) }
        let imported = try await repository.importFile(at: result.fileURL, originalName: result.displayName)
        if let source = result.source { try await applyCapturedSource(source, itemID: imported.item.id) }
        await reload(); selectionID = imported.item.id
        statusMessage = result.reused ? L("link.reused") : L("link.downloaded")
        _ = try workingCopy(for: imported.item, fresh: forceDownload || !preferStored)
        if result.openStudio { openInStudio(imported.item) }
        return BrowserImportResult(itemID: imported.item.id, name: imported.item.title, usedLibrary: false, openedStudio: result.openStudio)
    }
    func importSavedBrowserFile(_ file: URL, page: URL?, freshCopy: Bool = false) async throws -> String {
        guard let repository else { throw ShelfError.message(L("library.unavailable")) }
        await acquireWork(); defer { releaseWork() }
        let imported = try await repository.importFile(at: file)
        if let page, let canonical = try? MakerWorldLinkPolicy.canonicalPage(page.absoluteString, includeProfile: false) {
            try await repository.updateSource(id: imported.item.id, source: MakerWorldSource(pageURL: canonical.absoluteString))
        }
        _ = try workingCopy(for: imported.item, fresh: freshCopy)
        await reload()
        return imported.item.id
    }
    func saveSource(_ item: ShelfItem, page: String, profile: String) async throws {
        guard let repository else { throw ShelfError.message(L("library.unavailable")) }
        let profile = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = MakerWorldSource(pageURL: page.trimmingCharacters(in: .whitespacesAndNewlines), profileURL: profile.isEmpty ? nil : profile, capturedAt: Date())
        try await repository.updateSource(id: item.id, source: source)
        await reload()
    }
    func openStudioLink(_ url: URL) {
        OfficialStudioHandoff.open(url, preferredPath: preferences.studioPath) { [weak self] error in
            Task { @MainActor in if let error { self?.errorMessage = error.localizedDescription } }
        }
    }
    func handle(_ url: URL) async {
        if url.host == "chrome" {
            do {
                guard preferences.chromeEnabled else { throw ShelfError.message(L("chrome.enable")) }
                let link = try MakerWorldBrowserPolicy.chromeLink(url)
                _ = try await receiveNativeBrowserDownload(link)
            } catch { errorMessage = error.localizedDescription }
            return
        }
        if OfficialStudioHandoff.accepts(url) { openStudioLink(url); return }
        if url.isFileURL { await importFiles([url]); return }
        guard AppIdentity.makerWorldCaptureEnabled else { errorMessage = L("integration.unavailable"); return }
        await acquireWork(); defer { releaseWork() }
        statusMessage = L("link.resolving")
        do {
            let result = try await linkService.resolve(url)
            guard let repository else { throw ShelfError.message(L("library.unavailable")) }
            let imported = try await repository.importFile(at: result.fileURL, originalName: result.displayName)
            if let source = result.source { try await applyCapturedSource(source, itemID: imported.item.id) }
            await reload(); selectionID = imported.item.id
            statusMessage = result.reused ? L("link.reused") : L("link.downloaded")
            if result.openStudio { openInStudio(imported.item) }
        } catch { errorMessage = error.localizedDescription }
    }
    func applyCapturedSource(_ source: CapturedMakerWorldSource, itemID: String) async throws {
        guard let repository else { throw ShelfError.message(L("library.unavailable")) }
        let plates = source.plates?.map { WebPlateRecord(id: $0.id, name: $0.name, estimatedSeconds: $0.estimatedSeconds, weightGrams: $0.weightGrams, plateType: $0.plateType) }
        try await repository.updateSource(id: itemID, source: MakerWorldSource(pageURL: source.pageURL, profileURL: source.profileURL, capturedAt: source.capturedAt, title: source.title, profileTitle: source.profileTitle, estimatedSeconds: source.estimatedSeconds, plateCount: source.plateCount, plates: plates))
    }
    func savePreferences() {
        do { try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true); try JSONEncoder().encode(preferences).write(to: rootURL.appendingPathComponent("preferences.json"), options: .atomic) }
        catch { errorMessage = error.localizedDescription }
    }
    func selectStudio() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.applicationBundle]; panel.prompt = L("select")
        if panel.runModal() == .OK, let url = panel.url { preferences.studioPath = url.path; savePreferences() }
    }
    func selectInbox() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { preferences.archivePath = url.path; archiveSignatures = [:]; savePreferences(); Task { await scanStudioInbox() } }
    }
    func registerLinks() {
        for scheme in AppIdentity.linkSchemes(for: Bundle.main.bundleIdentifier ?? "") {
            NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme) { [weak self] error in
                Task { @MainActor in if let error { self?.errorMessage = error.localizedDescription } else { self?.statusMessage = L("link.registered") } }
            }
        }
    }
    func restoreStudioLinks() {
        guard let studio = NSWorkspace.shared.urlForApplication(withBundleIdentifier: OfficialStudioHandoff.bundleIdentifier),
              Bundle(url: studio)?.bundleIdentifier == OfficialStudioHandoff.bundleIdentifier else { errorMessage = L("studio.missing"); return }
        for scheme in OfficialStudioHandoff.schemes {
            NSWorkspace.shared.setDefaultApplication(at: studio, toOpenURLsWithScheme: scheme) { [weak self] error in
                Task { @MainActor in if let error { self?.errorMessage = error.localizedDescription } else { self?.statusMessage = L("link.restored") } }
            }
        }
    }
}
enum ShelfError: LocalizedError {
    case message(String)
    var errorDescription: String? { switch self { case .message(let message): return message } }
}
struct BrowserLocation: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    var opensMyCollections = false
    var restoresSession = false
    var opensNewTab = false
}
