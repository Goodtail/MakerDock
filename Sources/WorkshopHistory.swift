import SwiftUI
import PlateShelfCore

struct WorkshopSession: Codable {
    var title: String
    var sourceID: String?
    var turns: [WorkshopTurn] = []
    var composer = ""
    var interrupted = false
    var search = false
    var draft = ShapeDraft()
    var editing = false
    var target: Int?
    var selected: Int?
    var settings: ProcessValues?
    var modeling = false
    var attachment: String?
    var automaticTitle: Bool?
    var choice: WorkshopChoice?
    var pocket: PocketProposal?
    var explicitGeometry: Bool?
    var fusionDrafts: [UUID]?
    var surface: SurfacePoint?

    static let filename = "Session.json"

    func matchesDraft(_ other: Self?) -> Bool {
        guard let other else { return false }
        return fusionDrafts == other.fusionDrafts && surface == other.surface && sourceID == other.sourceID && pocket == other.pocket && title == other.title && composer == other.composer && search == other.search &&
            draft == other.draft && editing == other.editing && target == other.target &&
            selected == other.selected && settings == other.settings && modeling == other.modeling &&
            attachment == other.attachment && turns.last?.id == other.turns.last?.id &&
            interrupted == other.interrupted && automaticTitle == other.automaticTitle && choice == other.choice
    }

    static func load(at directory: URL) throws -> WorkshopSession? {
        let file = directory.appendingPathComponent(filename)
        let legacy = directory.appendingPathComponent("Conversation.json")
        let decoder = JSONDecoder()
        if FileManager.default.fileExists(atPath: file.path) {
            return try decoder.decode(Self.self, from: read(file))
        }
        guard FileManager.default.fileExists(atPath: legacy.path) else { return nil }
        let title = directory.deletingLastPathComponent().lastPathComponent.components(separatedBy: " ◆ ")[0]
        return try Self(title: title, turns: decoder.decode([WorkshopTurn].self, from: read(legacy)))
    }

    private static func read(_ file: URL) throws -> Data {
        let flags = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard flags.isRegularFile == true, flags.isSymbolicLink == false, (flags.fileSize ?? Int.max) < 16_000_000 else {
            throw CocoaError(.fileReadUnknown)
        }
        return try Data(contentsOf: file)
    }

    func write(to directory: URL) throws {
        let data = try JSONEncoder().encode(self)
        guard data.count < 16_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }
        try data.write(to: directory.appendingPathComponent(Self.filename), options: .atomic)
    }

    static func image(_ name: String?, in directory: URL?) -> URL? {
        guard let name, !name.contains("/"), let directory,
              ["jpg","png","jpeg"].contains((name as NSString).pathExtension.lowercased()) else { return nil }
        let images = directory.appendingPathComponent("Images")
        let url = images.appendingPathComponent(name)
        guard (try? images.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let flags = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]),
              flags.isSymbolicLink == false, flags.isRegularFile == true, (flags.fileSize ?? Int.max) <= 12_000_000 else { return nil }
        return url
    }
}

struct WorkshopEntry: Identifiable {
    let directory: URL
    var id: String { directory.standardizedFileURL.path }
    let title: String
    let modified: Date
    let sourceID: String?
    let legacy: Bool

    static func discover(in root: URL) -> [WorkshopEntry] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return folders.compactMap { project -> WorkshopEntry? in
            guard project.lastPathComponent.contains(" ◆ "), !Task.isCancelled else { return nil }
            let folder = project.appendingPathComponent("Workshop", isDirectory: true)
            for directory in [project, folder] {
                guard let values = try? directory.resourceValues(forKeys: keys),
                      values.isDirectory == true, values.isSymbolicLink == false else { return nil }
            }
            let legacy = !FileManager.default.fileExists(atPath: folder.appendingPathComponent(WorkshopSession.filename).path)
            let file = folder.appendingPathComponent(legacy ? "Conversation.json" : WorkshopSession.filename)
            guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  let session = try? WorkshopSession.load(at: folder) else { return nil }
            return WorkshopEntry(directory: folder, title: session.title, modified: date, sourceID: session.sourceID, legacy: legacy)
        }.sorted { $0.modified > $1.modified }
    }
}

extension LibraryViewModel {
    var workshopRoot: URL {
        preferences.projectsPath.isEmpty ? rootURL.appendingPathComponent("Projects") : URL(fileURLWithPath: preferences.projectsPath)
    }

    private var lastChat: URL { rootURL.appendingPathComponent("LastWorkshop.txt") }
    private func preferredChat(in entries: [WorkshopEntry]) -> WorkshopEntry? {
        if let name = try? String(contentsOf: lastChat, encoding: .utf8),
           let entry = entries.first(where: { $0.directory.deletingLastPathComponent().lastPathComponent == name }) {
            return entry
        }
        return entries.first
    }

    private func bookmarkChat(_ directory: URL) {
        let name = directory.deletingLastPathComponent().lastPathComponent
        try? Data(name.utf8).write(to: lastChat, options: .atomic)
    }

    func refreshChats() {
        chatRefresh?.cancel()
        let root = workshopRoot
        chatRefresh = Task { [weak self] in
            let list = await Task.detached(priority: .utility) { WorkshopEntry.discover(in: root) }.value
            guard !Task.isCancelled, let self, root == self.workshopRoot else { return }
            self.chats = list
            if self.filter == .workshop, self.workshop == nil {
                if let latest = self.preferredChat(in: list) { self.selectChat(latest) }
                else { self.newChat() }
            }
        }
    }

    func resumeWorkshop() {
        filter = .workshop
        if workshop == nil, let latest = preferredChat(in: chats) { selectChat(latest) }
        refreshChats()
    }

    func newChat() {
        workshop = WorkshopProject(source: nil)
        filter = .workshop
    }

    func selectChat(_ entry: WorkshopEntry) {
        bookmarkChat(entry.directory)
        let folder = entry.directory.deletingLastPathComponent().lastPathComponent
        let source = items.first { item in
            if let sourceID = entry.sourceID { return item.id == sourceID }
            return entry.legacy && item.projectFolder == folder && item.projectOrigin == nil
        }
        if workshop?.directory?.standardizedFileURL.path != entry.id {
            workshop = WorkshopProject(source: source, directory: entry.directory)
        }
        filter = .workshop
    }

    func openWorkshop(_ item: ShelfItem) {
        let base = workshopRoot.appendingPathComponent(item.projectFolder, isDirectory: true)
        let location = base.appendingPathComponent("Workshop", isDirectory: true).standardizedFileURL
        if let entry = chats.first(where: { $0.sourceID == item.id }) {
            selectChat(entry)
            return
        }
        if let existing = try? WorkshopSession.load(at: location),
           FileManager.default.fileExists(atPath: location.appendingPathComponent(WorkshopSession.filename).path),
           existing.sourceID != item.id {
            // Different versions may share a project. Keep their modeling state separate.
            workshop = WorkshopProject(source: item, separate: true)
        } else {
            workshop = WorkshopProject(source: item)
            if FileManager.default.fileExists(atPath: location.path) { bookmarkChat(location) }
        }
        filter = .workshop
    }

    func rememberChat(_ project: WorkshopProject, folder: URL, session: WorkshopSession) {
        if workshop?.id == project.id {
            if workshop?.directory == nil { workshop?.directory = folder }
            bookmarkChat(folder)
        }
        chatRefresh?.cancel()
        let entry = WorkshopEntry(directory: folder, title: session.title, modified: Date(),
                                  sourceID: session.sourceID, legacy: false)
        chats = [entry] + chats.filter { $0.id != entry.id }
    }
}

struct WorkshopHistory: View {
    @ObservedObject var model: LibraryViewModel
    @State private var query = ""
    private var rows: [WorkshopEntry] {
        query.isEmpty ? model.chats : model.chats.filter { $0.title.localizedStandardContains(query) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { query = ""; model.newChat() } label: {
                HStack {
                    Image(systemName: "square.and.pencil")
                    Text(L("chat.new"))
                    Spacer()
                    Text("⇧⌘N").font(.caption).opacity(0.8)
                }
            }.buttonStyle(WorkspaceButton(kind: .primary, height: 34))
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Design.secondary)
                TextField(L("chat.find"), text: $query).textFieldStyle(.plain)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain) }
            }.padding(.horizontal, 10).frame(height: 31).background(Design.canvas, in: RoundedRectangle(cornerRadius: 9))
            Text(L("chat.recent")).font(Design.caption).foregroundStyle(Design.secondary).padding(.leading, 10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if rows.isEmpty {
                        Text(L(query.isEmpty ? "chat.none" : "chat.noresult")).font(.caption).foregroundStyle(Design.secondary).padding(10)
                    }
                    ForEach(rows) { entry in
                        Button { model.selectChat(entry) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bubble.left").foregroundStyle(Design.secondary)
                                Text(entry.title).truncationMode(.tail)
                                Spacer(minLength: 0)
                            }
                        }.buttonStyle(WorkspaceButton(kind: model.workshop?.directory?.standardizedFileURL.path == entry.id ? .selected : .quiet))
                            .help(entry.title + "\n" + dateText(entry.modified))
                    }
                }
            }.frame(height: min(170, max(42, CGFloat(rows.count) * 34)))
        }.padding(.top, 8)
    }
}
