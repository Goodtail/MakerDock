import SwiftUI
import PlateShelfCore
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var model: LibraryViewModel
    @StateObject private var browser = MakerWorldWorkspace()
    @State private var recordItem: ShelfItem?
    @State private var showBatchPrint = false
    @Environment(\.controlActiveState) private var controlActiveState
    @FocusState private var sidebarFocused: Bool
    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: Design.sidebar, ideal: Design.sidebar, max: 260)
        } detail: {
            if model.filter.isBrowser {
                MakerWorldWorkspaceView(model: model, workspace: browser)
            } else if model.filter == .queue {
                PrintQueueView(model: model)
            } else {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        library.frame(maxWidth: .infinity, maxHeight: .infinity)
                        if !model.selectionMode, let item = model.selected {
                            Divider()
                            Group {
                                if item.isTrashed { TrashInspector(model: model, item: item) }
                                else { ItemInspector(model: model, item: item).id(item.id) }
                            }.frame(width: min(360, max(280, geometry.size.width * 0.36)))
                        }
                    }.frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
        }
        .font(Design.body).foregroundStyle(Design.ink)
        .toolbar {
            ToolbarItemGroup {
                if !model.filter.isBrowser {
                    Button { model.chooseFolder() } label: { Label(L("import.folder"), systemImage: "folder.badge.plus") }.disabled(model.isWorking)
                    Button { model.chooseFiles() } label: { Label(L("import.files"), systemImage: "plus") }.disabled(model.isWorking)
                    if !model.selectionMode, let item = model.selected {
                        if item.isTrashed {
                            Button { Task { await model.restore(item.id) } } label: { Label(L("복원"), systemImage: "arrow.uturn.backward") }.disabled(model.isWorking)
                        } else {
                            CategoryMenu(model: model, item: item)
                            Button(role: .destructive) { Task { await model.trash(item) } } label: { Label(L("휴지통으로 이동"), systemImage: "trash") }.disabled(model.isWorking)
                        }
                    }
                    Button { Task { await model.refresh() } } label: { Label(L("refresh"), systemImage: "arrow.clockwise") }.disabled(model.isWorking)
                }
                Button { model.workshop = WorkshopProject(source: nil) } label: {
                    Label(L("workshop.title"), systemImage: "cube.transparent")
                }.help(L("workshop.title"))
                Button { model.showSettings = true } label: { Label(L("settings"), systemImage: "gearshape") }
            }
        }
        .sheet(item: $model.workshop) { Workshop(model: model, project: $0) }
        .sheet(isPresented: $model.showSettings) { SettingsView(model: model) }
        .sheet(item: $model.categoryEditor) { request in CategoryEditorSheet(model: model, request: request) }
        .sheet(item: $model.fusionSelection) { selection in FusionSelectionSheet(model: model, selection: selection) }
        .onChange(of: model.filter) { filter in
            model.endSelection(); model.syncSelection()
            if filter.isBrowser { browser.show(model: model) }
        }
        .onChange(of: model.search) { _ in model.pruneSelection() }
        .sheet(isPresented: $showBatchPrint) { BatchPrintSheet(model: model, items: model.selectedItems) }
        .sheet(item: $recordItem) { item in PrintRecordSheet(model: model, item: item) }
        .onChange(of: model.browserRequest) { request in
            if request != nil { browser.show(model: model) }
        }
        .onChange(of: model.browserReloadRequest) { _ in browser.active?.browser.reload() }
        .alert(L("error.title"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button(L("ok"), role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            Task { @MainActor in
                var urls: [URL] = []
                for provider in providers {
                    let url: URL? = await withCheckedContinuation { continuation in
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
                    }
                    if let url { urls.append(url) }
                }
                await model.importFiles(urls)
            }
            return true
        }
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Design.small) {
                Image(AppIdentity.logo).resizable().interpolation(.high).scaledToFit()
                    .frame(width: 40, height: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Design.tiny) {
                    Text(AppIdentity.displayName).font(Design.heading)
                    Text(L("sidebar.subtitle")).font(Design.caption).foregroundStyle(Design.secondary)
                }
            }.padding(Design.large)
            List(selection: Binding<ShelfFilter?>(get: { model.filter }, set: { if let value = $0 { model.selectFilter(value) } })) {
                Section(L("탐색")) {
                    exploreRow(.makerWorld, icon: "globe")
                    exploreRow(.makerWorldCollections, icon: "square.stack")
                }
                Section(L("sidebar.library")) {
                    sideRow(.queue, icon: "list.number", count: model.printQueue.count)
                    sideRow(.all, icon: "square.grid.2x2", count: model.items.count)
                    sideRow(.favorites, icon: "star", count: model.items.filter(\.favorite).count)
                    sideRow(.printed, icon: "checkmark.circle", count: model.printedCount)
                    sideRow(.unprinted, icon: "tray", count: model.items.count - model.printedCount)
                    sideRow(.duplicates, icon: "square.on.square", count: model.items.filter { model.copyCount($0) > 1 }.count)
                }
                Section {
                    sideRow(.uncategorized, icon: "tray", count: model.items.filter { $0.categoryID == nil }.count)
                    ForEach(model.categories) { category in
                        sideRow(.category(category.id), icon: "folder", count: model.items.filter { $0.categoryID == category.id }.count, title: category.name)
                            .contextMenu {
                                Button(L("이름 변경…")) { model.categoryEditor = CategoryEditRequest(category: category) }
                                Button(L("분류 삭제 · 모델 유지"), role: .destructive) { Task { await model.deleteCategory(category) } }
                            }
                    }
                    Button { model.categoryEditor = CategoryEditRequest() } label: { Label(L("새 분류"), systemImage: "folder.badge.plus") }
                        .buttonStyle(.plain).foregroundStyle(Design.accent)
                } header: { Text(L("분류")) }
                Section { sideRow(.trash, icon: "trash", count: model.trashedItems.count) }
                Section(L("tags")) {
                    if model.allTags.isEmpty { Text(L("tags.empty")).font(Design.caption).foregroundStyle(Design.secondary) }
                    ForEach(model.allTags, id: \.self) { tag in sideRow(.tag(tag), icon: "tag", count: model.items.filter { $0.tags.contains(tag) }.count) }
                }
            }.listStyle(.sidebar).scrollContentBackground(.hidden).focused($sidebarFocused)
            VStack(alignment: .leading, spacing: Design.small) {
                Label(L("local.storage"), systemImage: "internaldrive").font(Design.value)
                Text(String(format: L("folder.count"), model.preferences.folders.count)).font(Design.caption).foregroundStyle(Design.secondary)
                Button(L("manage.folders")) { model.showSettings = true }.buttonStyle(.link).font(Design.caption)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14).dockGlass().padding(12)
        }
    }
    private func exploreRow(_ filter: ShelfFilter, icon: String) -> some View {
        Button { model.selectFilter(filter) } label: {
            Label { Text(filter.title) } icon: { Image(systemName: icon).foregroundStyle(model.filter == filter ? Color.white : Design.accent) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Design.tiny).contentShape(Rectangle())
                .foregroundStyle(model.filter == filter ? Color.white : Design.ink)
        }.buttonStyle(.plain)
            .listRowBackground(RoundedRectangle(cornerRadius: 8).fill(model.filter == filter ? Design.action : Color.clear))
            .help(L("browser.sidebarHelp"))
    }
    private func sideRow(_ filter: ShelfFilter, icon: String, count: Int? = nil, title: String? = nil) -> some View {
        // Match the native blue selection; keep the inactive gray selection readable.
        let highlighted = model.filter == filter && sidebarFocused && controlActiveState != .inactive
        return HStack {
            Label { Text(title ?? filter.title) } icon: { Image(systemName: icon).foregroundStyle(highlighted ? Color.white : Design.accent) }
                .foregroundStyle(highlighted ? Color.white : Design.ink)
            Spacer()
            if let count {
                Text("\(count)").foregroundStyle(highlighted ? Color.white : Design.secondary)
                    .monospacedDigit().font(Design.caption)
            }
        }.tag(filter).padding(.vertical, Design.tiny)
    }
    private var libraryTitle: some View {
        VStack(alignment: .leading, spacing: Design.small) {
            Text(model.filterTitle).font(Design.title)
            Text(String(format: L("library.count"), model.visibleItems.count)).font(Design.body).foregroundStyle(Design.secondary)
        }.fixedSize(horizontal: false, vertical: true)
    }
    private var libraryTools: some View {
        HStack(spacing: Design.small) {
            Toggle(isOn: $model.groupVersions) { Image(systemName: "square.stack.3d.up") }
                .toggleStyle(.button).help(L("project.group")).disabled(model.selectionMode || model.filter == .trash)
            Button(model.selectionMode ? L("done") : L("batch.select")) {
                if model.selectionMode { model.endSelection() } else { model.selectionMode = true }
            }.disabled(model.isWorking)
            Menu {
                ForEach(ShelfSort.allCases, id: \.self) { order in
                    Button { model.sort = order } label: {
                        if model.sort == order { Label(order.title, systemImage: "checkmark") }
                        else { Text(order.title) }
                    }
                }
            } label: { Label(model.sort.title, systemImage: "arrow.up.arrow.down") }.menuStyle(.borderlessButton)
            Spacer(minLength: 0)
            Picker(L("view.mode"), selection: $model.listMode) {
                Image(systemName: "square.grid.2x2").tag(false)
                Image(systemName: "list.bullet").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 76)
        }
    }
    private var library: some View {
        let groups = model.projects
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Design.regular) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: Design.regular) { libraryTitle; Spacer(minLength: Design.small); libraryTools }
                    VStack(alignment: .leading, spacing: Design.medium) { libraryTitle; libraryTools }
                }

                if model.filter == .trash {
                    Text(L("MakerDock 보관 파일을 휴지통에 보관합니다. 복원하면 분류·메모·출력 기록도 돌아옵니다. 외부 원본은 유지됩니다."))
                        .font(Design.caption).foregroundStyle(Design.secondary)
                }
                HStack(spacing: Design.small) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Design.secondary)
                    TextField(L("search.placeholder"), text: $model.search).textFieldStyle(.plain)
                    if !model.search.isEmpty { Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain) }
                }.padding(Design.medium).dockGlass(22)
                if model.selectionMode { LibrarySelectionBar(model: model, showPrint: $showBatchPrint) }
            }.padding(Design.large)
            if model.visibleItems.isEmpty {
                Spacer()
                VStack(spacing: Design.regular) {
                    Image(systemName: model.filter == .trash ? "trash" : model.items.isEmpty ? "shippingbox" : "magnifyingglass").font(.system(size: Design.jumbo)).foregroundStyle(Design.secondary)
                    Text(model.filter == .trash && model.search.isEmpty ? L("휴지통이 비어 있습니다") : model.items.isEmpty ? L("empty.title") : L("search.empty")).font(Design.heading)
                    Text(model.filter == .trash && model.search.isEmpty ? L("삭제한 모델을 여기에서 복원할 수 있습니다.") : model.items.isEmpty ? L("empty.description") : L("search.retry")).multilineTextAlignment(.center).foregroundStyle(Design.secondary)
                    if model.items.isEmpty && model.filter != .trash { Button(L("import.folder")) { model.chooseFolder() }.buttonStyle(.borderedProminent).tint(Design.action).foregroundStyle(Color.white).disabled(model.isWorking) }
                    else { Button(L("filter.reset")) { model.search = ""; model.filter = .all } }
                }.padding(Design.xlarge)
                Spacer()
            } else {
                ScrollView {
                    if model.listMode {
                        LazyVStack(spacing: Design.small) { ForEach(groups.rows) { item in modelRow(item).overlay(alignment: .topTrailing) { groups.badge(item) } } }.padding(.horizontal, Design.large)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: Design.cardMin, maximum: Design.cardMax), spacing: Design.regular)], spacing: Design.regular) {
                            ForEach(groups.rows) { item in
                                ModelCard(item: item, imageURL: model.imageURL(item), selected: model.selectionMode ? model.selectedIDs.contains(item.id) : model.selectionID == item.id, printed: model.isPrinted(item), estimate: model.displayedEstimate(item), selectionMode: model.selectionMode) { model.selectItem(item) }
                                    .overlay(alignment: .topLeading) { groups.badge(item) }
                                    .contextMenu { itemMenu(item) }
                            }
                        }.padding(.horizontal, Design.large).padding(.bottom, Design.large)
                    }
                }
            }
            Divider()
            HStack(spacing: Design.small) {
                if model.isWorking { ProgressView().controlSize(.small) }
                else { Image(systemName: "checkmark.circle").foregroundStyle(Design.accent) }
                Text(model.statusMessage.isEmpty ? L("status.ready") : model.statusMessage).lineLimit(1)
                if let id = model.lastTrashedID {
                    Button(L("삭제 취소")) { Task { await model.restore(id) } }.buttonStyle(.link).disabled(model.isWorking)
                }
                Spacer()
                if model.duplicateCount > 0 { Text(String(format: L("duplicates.merged"), model.duplicateCount)).lineLimit(1) }
            }.font(Design.caption).foregroundStyle(Design.secondary).padding(Design.medium)
        }.background(Design.canvas)
    }
    private func modelRow(_ item: ShelfItem) -> some View {
        Button { model.selectItem(item) } label: {
            HStack(spacing: Design.regular) {
                if model.selectionMode { Image(systemName: model.selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(Design.accent) }
                ModelImage(url: model.imageURL(item)).frame(width: Design.hero, height: Design.hero)
                VStack(alignment: .leading, spacing: Design.tiny) {
                    Text(item.title).font(Design.value).lineLimit(1)
                    Text(item.profileTitle ?? item.readableName).font(Design.caption).foregroundStyle(Design.secondary).lineLimit(1)
                }
                Spacer()
                EstimateLabel(estimate: model.displayedEstimate(item))
                if model.isPrinted(item) { Label(L("출력 완료"), systemImage: "checkmark.circle.fill").foregroundStyle(Design.accent).font(Design.caption) }
                if item.favorite { Image(systemName: "star.fill").foregroundStyle(Design.accent) }
            }.padding(Design.medium).background((model.selectionMode ? model.selectedIDs.contains(item.id) : model.selectionID == item.id) ? Design.selection : Design.surface, in: RoundedRectangle(cornerRadius: Design.imageRadius))
        }.buttonStyle(.plain).contextMenu { itemMenu(item) }
    }
    @ViewBuilder private func itemMenu(_ item: ShelfItem) -> some View {
        if model.selectionMode {
            Button(model.selectedIDs.contains(item.id) ? L("batch.deselectItem") : L("batch.selectItem")) { model.selectItem(item) }
        } else if item.isTrashed {
            Button(L("복원")) { Task { await model.restore(item.id) } }.disabled(model.isWorking)
            Button(L("finder.reveal")) { model.reveal(item) }
        } else {
        CategoryMenu(model: model, item: item)
        Divider()
        Button(model.isQueued(item) ? L("queue.show") : L("queue.add")) {
            if model.isQueued(item) { model.filter = .queue }
            else { Task { await model.enqueue([item]) } }
        }.disabled(model.isWorking)
        Button(L("studio.open")) { model.openInStudio(item) }
        Button(L("browser.openClean")) { model.openInStudio(item, fresh: true) }
        Button(L("fusion.open")) { model.openInFusion(item) }.disabled(model.fusionOpeningID != nil || model.isWorking)
        Button(model.isPrinted(item) ? L("출력 기록 추가…") : L("출력 완료로 표시…")) { recordItem = item }.disabled(model.isWorking)
        Button(item.favorite ? L("favorite.remove") : L("favorite.add")) { model.toggleFavorite(item) }
        Button(L("finder.reveal")) { model.reveal(item) }
        Divider()
        Button(L("휴지통으로 이동"), role: .destructive) { Task { await model.trash(item) } }.disabled(model.isWorking)
        }
    }
}

struct ModelImage: View {
    let url: URL?
    var body: some View {
        ZStack {
            Design.preview
            if let url, let image = ThumbnailCache.shared.image(at: url) {
                Image(nsImage: image).resizable().scaledToFit().padding(Design.small)
            } else {
                Image(systemName: "cube.transparent").font(.system(size: Design.xlarge)).foregroundStyle(Design.secondary)
            }
        }.clipShape(RoundedRectangle(cornerRadius: Design.imageRadius))
    }
}
@MainActor final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()
    func image(at url: URL) -> NSImage? {
        if let image = cache.object(forKey: url.path as NSString) { return image }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: url.path as NSString); return image
    }
}
struct ModelCard: View {
    let item: ShelfItem
    let imageURL: URL?
    let selected: Bool
    let printed: Bool
    let estimate: PrintEstimate?
    var selectionMode = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ModelImage(url: imageURL).frame(height: Design.imageHeight)
                    .overlay(alignment: .topLeading) {
                        if selectionMode { Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(Design.accent).padding(Design.tiny).background(Design.surface, in: Circle()).padding(Design.small) }
                    }
                    .overlay(alignment: .topTrailing) {
                        if item.favorite { Image(systemName: "star.fill").foregroundStyle(Design.accent).padding(Design.small).background(Design.surface, in: Circle()).padding(Design.small) }
                    }
                VStack(alignment: .leading, spacing: Design.small) {
                    Text(item.title).font(Design.value).lineLimit(2).frame(height: Design.xlarge, alignment: .topLeading).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: Design.tiny) {
                        Text(item.materials.first ?? L("material.unknown"))
                        Text("·")
                        Text(item.plates.count == 1 ? L("plates.single") : String(format: L("plates.count"), item.plates.count))
                        Spacer(minLength: 0)
                        if printed { Label(L("출력 완료"), systemImage: "checkmark.circle.fill").foregroundStyle(Design.accent).fixedSize() }
                    }.font(Design.caption).foregroundStyle(Design.secondary)
                    EstimateLabel(estimate: estimate)
                }.padding(Design.medium)
            }
            .background(selected || hover ? Design.selection : Design.surface.opacity(0.86))
            .clipShape(RoundedRectangle(cornerRadius: Design.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: Design.cardRadius).strokeBorder(selected ? Design.accent : Design.divider, lineWidth: selected ? 2 : 1))
            .shadow(color: Design.shadow.opacity(selected || hover ? 0.15 : 0.06), radius: selected || hover ? 12 : 5, y: 3)
        }.buttonStyle(.plain).onHover { hover = $0 }.help(item.title)
    }
}
