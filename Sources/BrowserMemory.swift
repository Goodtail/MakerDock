import SwiftUI
import WebKit

struct BrowsingPage: Codable, Identifiable {
    let url: URL
    let title: String
    var collection = false
    var active = false
    var date = Date()
    var id: URL { url }

    static func safe(_ url: URL) -> URL? {
        guard MakerWorldBrowserPolicy.isMakerWorld(url), url.absoluteString.utf8.count <= 4096,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let path = url.path.lowercased()
        guard path.range(of: #"^/(?:[a-z]{2}(?:-[a-z]+)?/?)?(?:(?:models|search|makerlab|collections|categories|contests|@[^/]+)(?:/.*)?)?$"#, options: .regularExpression) != nil,
              !path.contains("download"), !path.contains("login"), !path.contains("oauth"), !path.contains("callback"),
              !path.hasSuffix(".3mf") else { return nil }
        let query = parts.queryItems?.filter { ["keyword","page","profileId","category","from"].contains($0.name) }
        parts.queryItems = query?.isEmpty == false ? query : nil
        if parts.fragment?.range(of: #"^profileId-[0-9]+$"#, options: .regularExpression) == nil { parts.fragment = nil }
        return parts.url
    }
}

struct BrowserMemory: Codable {
    var tabs = [BrowsingPage]()
    var history = [BrowsingPage]()
    var saved = [BrowsingPage]()
    static func read(_ file: URL) -> Self {
        guard let data = try? Data(contentsOf: file), let memory = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return memory
    }
}

extension MakerWorldWorkspace {
    func restore(_ model: LibraryViewModel) {
        guard memoryFile == nil else { return }
        let file = model.rootURL.appendingPathComponent("browsing.json")
        let memory = BrowserMemory.read(file)
        history = memory.history.filter { BrowsingPage.safe($0.url) == $0.url }
        saved = memory.saved.filter { BrowsingPage.safe($0.url) == $0.url }
        for page in memory.tabs {
            guard let url = BrowsingPage.safe(page.url) else { continue }
            let section: ShelfFilter = page.collection ? .makerWorldCollections : .makerWorld
            let tab = add(in: section, request: nil, foreground: false)
            tab.pending = url
            tab.browser.currentURL = url
            tab.browser.title = page.title
            if page.active { selections[section] = tab.id }
        }
        memoryFile = file
    }

    func loadPending() {
        if let tab = active, let url = tab.pending { tab.pending = nil; tab.browser.load(url) }
    }

    func remember(_ tab: MakerWorldTab) {
        guard tabs.contains(where: { $0 === tab }), let url = BrowsingPage.safe(tab.browser.currentURL) else { return }
        let page = BrowsingPage(url: url, title: String(tab.browser.title.prefix(180)))
        if history.first?.url != url || history.first?.title != page.title {
            history = [page] + history.filter { $0.url != url }.prefix(299)
        }
        persist()
    }

    func persist() {
        guard let file = memoryFile else { return }
        let pages = tabs.compactMap { tab -> BrowsingPage? in
            guard let url = BrowsingPage.safe(tab.pending ?? tab.browser.currentURL) else { return nil }
            return BrowsingPage(url: url, title: String(tab.browser.title.prefix(180)),
                                collection: tab.section == .makerWorldCollections, active: selections[tab.section] == tab.id)
        }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(BrowserMemory(tabs: pages, history: history, saved: saved)).write(to: file, options: .atomic)
        }
        catch { memoryError = error.localizedDescription }
    }

    func collectVisible() async {
        guard let view = active?.browser.webView, let url = view.url, MakerWorldBrowserPolicy.isMakerWorld(url),
              url.pathComponents.contains("collections") else { memoryError = L("memory.hint"); return }
        do {
            let result = try await view.evaluateJavaScript("""
            Array.from(document.querySelectorAll('main a[href*="/models/"], article a[href*="/models/"], a[href*="/models/"]'))
              .slice(0,1000).map(a=>[a.href,(a.querySelector('img')?.alt||a.title||a.innerText||'').trim().slice(0,180)])
            """)
            var found = Set<String>()
            var additions = [BrowsingPage]()
            for pair in result as? [[String]] ?? [] where pair.count == 2 {
                guard let key = MakerWorldBrowserPolicy.modelKey(pair[0]), found.insert(key).inserted,
                      let address = URL(string: pair[0]), let url = BrowsingPage.safe(address) else { continue }
                additions.append(BrowsingPage(url: url, title: pair[1].isEmpty ? url.lastPathComponent : pair[1]))
            }
            guard !additions.isEmpty else { memoryError = L("memory.hint"); return }
            saved = additions + saved.filter { !found.contains(MakerWorldBrowserPolicy.modelKey($0.url.absoluteString) ?? "") }
            memoryError = nil
            persist()
        } catch { memoryError = error.localizedDescription }
    }
}

struct BrowserLibrary: View {
    @ObservedObject var workspace: MakerWorldWorkspace
    @ObservedObject var model: LibraryViewModel
    @Environment(\.dismiss) var dismiss
    @State var collection: Bool
    @State private var preview: ShelfItem?
    @State private var query = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Picker("", selection: $collection) {
                    Text(L("memory.history")).tag(false)
                    Text(L("memory.saved")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button(L("done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if collection {
                Text(L("memory.hint")).foregroundStyle(.secondary)
                Button(L("memory.index")) { Task { await workspace.collectVisible() } }
            }
            if let error = workspace.memoryError { Text(error).foregroundStyle(.orange) }
            TextField(L("search.placeholder"), text: $query).textFieldStyle(.roundedBorder)
            let pages = collection ? workspace.saved : workspace.history
            List(pages.filter { query.isEmpty || ($0.title + $0.url.path).localizedCaseInsensitiveContains(query) }) { page in
                HStack {
                    let key = MakerWorldBrowserPolicy.modelKey(page.url.absoluteString)
                    let match = key == nil ? nil : model.items.first { MakerWorldBrowserPolicy.modelKey($0.makerWorldSource?.pageURL ?? "") == key }
                    if let match { ModelImage(url: model.imageURL(match)).frame(width: 58, height: 52) }
                    Button {
                        if let tab = workspace.visibleTabs.first(where: { $0.browser.currentURL == page.url }) { workspace.select(tab.id) }
                        else { workspace.add(in: workspace.section, request: URLRequest(url: page.url), foreground: true) }
                        dismiss()
                    } label: {
                        VStack(alignment: .leading) {
                            Text(page.title).lineLimit(1).font(.headline)
                            Text(page.url.path).lineLimit(1).foregroundStyle(.secondary)
                            Text(page.date.formatted()).font(.caption)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if let match {
                        Button { preview = match } label: { Image(systemName: "cube") }
                    }
                    Button {
                        if collection { workspace.saved.removeAll { $0.url == page.url } }
                        else { workspace.history.removeAll { $0.url == page.url } }
                        workspace.persist()
                    } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }.padding(.vertical, 4)
            }
            HStack {
                Text("\(pages.count)").foregroundStyle(.secondary)
                Spacer()
                if !collection {
                    Button(L("memory.clear"), role: .destructive) {
                        workspace.history = []
                        UserDefaults.standard.removeObject(forKey: "browser.lastModel")
                        workspace.persist()
                    }
                }
            }
        }.padding(22).frame(width: 580, height: 530)
        .sheet(item: $preview) { ModelPreview(item: $0, model: model) }
    }
}
