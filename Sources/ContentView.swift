import SwiftUI
import PlateShelfCore
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var model: LibraryViewModel
    @StateObject private var browser = MakerWorldWorkspace()
    @State private var recordItem: ShelfItem?
    @State private var showBatchPrint = false
    @State private var preview: ShelfItem?
    @State private var panel = "desk.overview"
    @State private var statusVisible = false
    var body: some View {
        NavigationSplitView {
            WorkspaceNavigation(model: model)
                .navigationSplitViewColumnWidth(min: Design.sidebar, ideal: Design.sidebar, max: 280)
        } detail: {
            if model.filter == .workshop {
                if let project = model.workshop {
                    Workshop(model: model, project: project).id(project.id)
                } else { ProgressView() }
            } else if model.filter.isBrowser {
                MakerWorldWorkspaceView(model: model, workspace: browser)
            } else if model.filter == .queue {
                PrintQueueView(model: model)
            } else {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        library(width: geometry.size.width - (model.selectionMode || model.selected == nil ? 0 : inspectorWidth(geometry.size.width) + 1)).frame(maxWidth: .infinity, maxHeight: .infinity)
                        if !model.selectionMode, let item = model.selected {
                            Divider()
                            Group {
                                if item.isTrashed { TrashInspector(model: model, item: item) }
                                else { ItemInspector(model: model, item: item, panel: $panel).id(item.id) }
                            }.frame(width: inspectorWidth(geometry.size.width))
                        }
                    }.frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
        }
        .font(Design.body).foregroundStyle(Design.ink)
        .sheet(item: $preview) { ModelPreview(item: $0, model: model) }
        .task(id: model.statusMessage) {
            guard !model.statusMessage.isEmpty else { statusVisible = false; return }
            statusVisible = true
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { statusVisible = false }
        }
        .task(id: model.preferences.projectsPath) { model.refreshChats() }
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
    private func inspectorWidth(_ width: CGFloat) -> CGFloat {
        min(356, max(282, width * 0.305))
    }

    private var importMenu: some View {
        Menu {
            Button(L("import.files")) { model.chooseFiles() }
            Button(L("import.folder")) { model.chooseFolder() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                Text(L("desk.import")).font(.system(size: 13, weight: .semibold))
            }.foregroundStyle(Design.canvas).padding(.horizontal, 12).frame(height: 33)
                .background(Design.ink, in: RoundedRectangle(cornerRadius: 10))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(model.isWorking)
    }
    private func libraryTools(compact: Bool) -> some View {
        HStack(spacing: 5) {
            Menu {
                ForEach(ShelfSort.allCases, id: \.self) { order in
                    Button { model.sort = order } label: {
                        if model.sort == order { Label(order.title, systemImage: "checkmark") }
                        else { Text(order.title) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.arrow.down")
                    if !compact { Text(model.sort.title).font(Design.value) }
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }.foregroundStyle(Design.ink).padding(.horizontal, 7).frame(height: 32).contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(model.sort.title)
            Rectangle().fill(Design.divider).frame(width: 1, height: 18).padding(.horizontal, 3)
            WorkspaceIcon(symbol: "square.stack", hint: L("project.group"), active: model.groupVersions && !model.selectionMode && model.filter != .trash) {
                model.groupVersions.toggle()
            }.disabled(model.selectionMode || model.filter == .trash)
            WorkspaceIcon(symbol: "square.grid.2x2", hint: L("desk.grid"), active: !model.listMode) { model.listMode = false }
            WorkspaceIcon(symbol: "list.bullet", hint: L("desk.list"), active: model.listMode) { model.listMode = true }
        }
    }

    private func library(width: CGFloat) -> some View {
        let groups = model.projects
        let inset: CGFloat = width < 490 ? 16 : 26
        let spacing: CGFloat = width < 490 ? 12 : 18
        let available = max(width - 2 * inset, 1)
        let columns = max(1, Int((available + spacing) / (width < 490 ? 168 : 211)))
        let cardWidth = (available - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 17) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.filterTitle).font(width < 480 ? Design.detailTitle : Design.title)
                            .tracking(-0.6).lineLimit(1).help(model.filterTitle)
                        if groups.rows.count != model.visibleItems.count {
                            Text(String(format: L("desk.projectCount"), groups.rows.count, model.visibleItems.count))
                                .font(Design.caption).foregroundStyle(Design.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Button(model.selectionMode ? L("done") : L("batch.select")) {
                        if model.selectionMode { model.endSelection() } else { model.selectionMode = true }
                    }.buttonStyle(WorkspaceButton(kind: .outline, height: 33)).disabled(model.isWorking)
                    if model.filter != .trash && !model.selectionMode { importMenu }
                }
                HStack(spacing: 8) {
                    LibrarySearch(query: $model.search, compact: width < 560)
                    Spacer(minLength: 0)
                    libraryTools(compact: width < 550)
                }
                if model.filter == .trash {
                    Text(L("MakerDock 보관 파일을 휴지통에 보관합니다. 복원하면 분류·메모·출력 기록도 돌아옵니다. 외부 원본은 유지됩니다."))
                        .font(Design.caption).foregroundStyle(Design.secondary)
                }
                if model.selectionMode { LibrarySelectionBar(model: model, showPrint: $showBatchPrint) }
            }.padding(.horizontal, inset).padding(.vertical, 21)
            if groups.rows.isEmpty {
                Spacer()
                VStack(spacing: Design.regular) {
                    Image(systemName: model.filter == .trash ? "trash" : model.items.isEmpty ? "shippingbox" : "magnifyingglass").font(.system(size: Design.jumbo)).foregroundStyle(Design.secondary)
                    Text(model.filter == .trash && model.search.isEmpty ? L("휴지통이 비어 있습니다") : model.items.isEmpty ? L("desk.pick") : L("search.empty")).font(Design.heading)
                    Text(model.filter == .trash && model.search.isEmpty ? L("삭제한 모델을 여기에서 복원할 수 있습니다.") : model.items.isEmpty ? L("empty.description") : L("search.retry")).multilineTextAlignment(.center).foregroundStyle(Design.secondary)
                    if model.items.isEmpty && model.filter != .trash { Button(L("import.folder")) { model.chooseFolder() }.buttonStyle(WorkspaceButton(kind: .primary)).disabled(model.isWorking) }
                    else { Button(L("filter.reset")) { model.search = ""; model.filter = .all } }
                }.padding(Design.xlarge)
                Spacer()
            } else {
                ScrollView {
                    if model.listMode {
                        LazyVStack(spacing: 2) {
                            ForEach(groups.rows) { item in
                                modelRow(item, versions: groups.versions[item.id]?.count ?? 1, compact: width < 510)
                            }
                        }.padding(.horizontal, inset).padding(.bottom, 24)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: spacing, alignment: .top), count: columns), spacing: 23) {
                            ForEach(groups.rows) { item in
                                ModelCard(item: item, imageURL: model.imageURL(item),
                                          selected: model.selectionMode ? model.selectedIDs.contains(item.id) : model.selectionID == item.id,
                                          printed: model.isPrinted(item), estimate: model.displayedEstimate(item),
                                          selectionMode: model.selectionMode, versions: groups.versions[item.id]?.count ?? 1,
                                          imageHeight: max(112, min(258, cardWidth * 0.74)),
                                          select: { model.selectItem(item) },
                                          showVersions: { model.selectItem(item); panel = "desk.files" },
                                          inspect: { preview = item },
                                          favorite: { model.toggleFavorite(item) })
                                    .contextMenu { itemMenu(item) }
                            }
                        }.padding(.horizontal, inset).padding(.top, 4).padding(.bottom, 36)
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Design.canvas)
            .overlay(alignment: .bottom) {
                if model.isWorking || statusVisible || model.lastTrashedID != nil {
                    HStack(spacing: 9) {
                        if model.isWorking { ProgressView().controlSize(.small) }
                        else { Image(systemName: "checkmark.circle") }
                        Text(model.statusMessage).lineLimit(1)
                        if let id = model.lastTrashedID {
                            Button(L("삭제 취소")) { Task { await model.restore(id) } }.buttonStyle(.link).disabled(model.isWorking)
                            WorkspaceIcon(symbol: "xmark", hint: L("done")) { model.lastTrashedID = nil }
                        }
                    }.font(Design.caption).padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule()).dockGlass(22).padding(14)
                }
            }
    }
    private func modelRow(_ item: ShelfItem, versions: Int, compact: Bool) -> some View {
        let selected = model.selectionMode ? model.selectedIDs.contains(item.id) : model.selectionID == item.id
        return Button { model.selectItem(item) } label: {
            HStack(spacing: 12) {
                if model.selectionMode { Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(Design.accent) }
                CoverArt(url: model.imageURL(item)).frame(width: 64, height: 52).clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(item.readableName).font(Design.caption).foregroundStyle(Design.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if versions > 1 { Label("\(versions)", systemImage: "square.stack").font(Design.caption) }
                if !compact { Text(item.materials.first ?? "—").foregroundStyle(Design.secondary).font(Design.caption) }
                if let estimate = model.displayedEstimate(item) { Text(timeText(estimate.seconds)).font(Design.caption).monospacedDigit() }
                if model.isPrinted(item) { Image(systemName: "checkmark.circle").foregroundStyle(Design.accent).help(L("출력 완료")) }
                if item.favorite { Image(systemName: "star.fill").foregroundStyle(Design.accent) }
            }.frame(maxWidth: .infinity)
        }.buttonStyle(WorkspaceButton(kind: selected ? .selected : .quiet, height: 68, inset: 8))
            .contextMenu { itemMenu(item) }
    }
    @ViewBuilder private func itemMenu(_ item: ShelfItem) -> some View {
        if model.selectionMode {
            Button(model.selectedIDs.contains(item.id) ? L("batch.deselectItem") : L("batch.selectItem")) { model.selectItem(item) }
        } else if item.isTrashed {
            Button(L("복원")) { Task { await model.restore(item.id) } }.disabled(model.isWorking)
            Button(L("finder.reveal")) { model.reveal(item) }
        } else {
        Button(L("mesh.preview")) { preview = item }
        Button(L("workshop.title")) { model.openWorkshop(item) }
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
    var plateStage = false
    var body: some View {
        ZStack {
            if plateStage {
                LinearGradient(colors: [Color(white: 0.925), Color(white: 0.80)], startPoint: .topLeading, endPoint: .bottomTrailing)
            } else { Design.preview }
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
