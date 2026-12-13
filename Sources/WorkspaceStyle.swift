import SwiftUI

enum WorkspaceButtonKind { case primary, outline, quiet, selected, accent }

struct WorkspaceButton: ButtonStyle {
    var kind: WorkspaceButtonKind = .quiet
    var height: CGFloat = 32
    var inset: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        Surface(label: configuration.label, pressed: configuration.isPressed, style: self)
    }

    private struct Surface: View {
        let label: Configuration.Label
        let pressed: Bool
        let style: WorkspaceButton
        @State private var hover = false
        @Environment(\.isEnabled) var enabled
        @Environment(\.accessibilityReduceMotion) var reduce
        var body: some View {
            let primary = style.kind == .primary
            let rounded = RoundedRectangle(cornerRadius: min(10, style.height / 3), style: .continuous)
            label.font(.system(size: 13, weight: primary ? .semibold : .medium))
                .lineLimit(1)
                .foregroundStyle(primary ? Design.canvas : style.kind == .accent ? Design.accent : Design.ink)
                .padding(.horizontal, style.inset).frame(height: style.height)
                .background(primary ? Design.ink : style.kind == .selected ? Design.selection : Color.clear, in: rounded)
                .background(style.kind == .accent ? Design.accent.opacity(0.09) : .clear, in: rounded)
                .overlay(rounded.strokeBorder(style.kind == .outline ? Design.divider : .clear))
                .overlay(rounded.fill((primary ? Design.canvas : Design.ink).opacity(pressed ? 0.14 : hover && enabled ? 0.065 : 0)).allowsHitTesting(false))
                .contentShape(rounded).opacity(enabled ? 1 : 0.42)
                .scaleEffect(pressed && !reduce ? 0.985 : 1)
                .animation(reduce ? nil : .easeOut(duration: 0.13), value: hover)
                .onHover { hover = $0 }
        }
    }
}

struct WorkspaceIcon: View {
    let symbol: String
    let hint: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22)
        }.buttonStyle(WorkspaceButton(kind: active ? .selected : .quiet, height: 30, inset: 4))
            .help(hint).accessibilityLabel(hint)
    }
}

struct WorkspaceNavigation: View {
    @ObservedObject var model: LibraryViewModel
    private func heading(_ name: String) -> some View {
        Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(Design.secondary)
            .padding(.leading, 11).padding(.top, 17).padding(.bottom, 4)
    }
    private func row(_ filter: ShelfFilter, _ icon: String, _ count: Int? = nil, title: String? = nil) -> some View {
        let active = model.filter == filter
        return Button { model.selectFilter(filter) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .regular))
                    .frame(width: 18).foregroundStyle(active ? Design.accent : Design.ink)
                Text(title ?? filter.title).font(.system(size: 13.5, weight: active ? .semibold : .regular))
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if let count, count > 0 {
                    Text("\(count)").font(Design.caption).monospacedDigit().foregroundStyle(Design.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(WorkspaceButton(kind: active ? .selected : .quiet, height: 34))
            .accessibilityAddTraits(active ? .isSelected : [])
            .help(filter.isBrowser ? L("browser.sidebarHelp") : title ?? filter.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(AppIdentity.logo).resizable().interpolation(.high).scaledToFit().frame(width: 27, height: 27)
                Text(AppIdentity.displayName).font(.system(size: 15, weight: .semibold)).tracking(-0.45).lineLimit(1).minimumScaleFactor(0.76)
                Spacer(minLength: 2)
                WorkspaceIcon(symbol: "arrow.clockwise", hint: L("refresh")) {
                    if model.filter.isBrowser { model.browserReloadRequest += 1 }
                    else { Task { await model.refresh() } }
                }.disabled(model.isWorking)
            }.padding(.leading, 4).padding(.bottom, 16)
            Button { model.workshop = WorkshopProject(source: nil) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.pencil").font(.system(size: 15)).frame(width: 18)
                    Text(L("desk.new"))
                    Spacer()
                    Text("⇧⌘N").font(.system(size: 11)).opacity(0.7)
                }
            }.buttonStyle(WorkspaceButton(kind: .primary, height: 37))
                .keyboardShortcut("n", modifiers: [.command,.shift])
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    heading(L("탐색"))
                    row(.makerWorld, "globe")
                    row(.makerWorldCollections, "bookmark")
                    heading(L("sidebar.library"))
                    row(.all, "square.grid.2x2", model.items.count)
                    row(.favorites, "star", model.items.filter(\.favorite).count)
                    row(.queue, "list.number", model.printQueue.count)
                    row(.printed, "checkmark.circle", model.printedCount)
                    row(.unprinted, "circle.dashed", model.items.count - model.printedCount)
                    row(.duplicates, "square.on.square", model.items.filter { model.copyCount($0) > 1 }.count)
                    HStack {
                        heading(L("분류"))
                        Spacer()
                        WorkspaceIcon(symbol: "plus", hint: L("새 분류")) { model.categoryEditor = CategoryEditRequest() }.padding(.top, 12)
                    }
                    row(.uncategorized, "tray", model.items.filter { $0.categoryID == nil }.count)
                    ForEach(model.categories) { category in
                        row(.category(category.id), "folder", model.items.filter { $0.categoryID == category.id }.count, title: category.name)
                            .contextMenu {
                                Button(L("이름 변경…")) { model.categoryEditor = CategoryEditRequest(category: category) }
                                Button(L("분류 삭제 · 모델 유지"), role: .destructive) { Task { await model.deleteCategory(category) } }
                            }
                    }
                    if !model.allTags.isEmpty {
                        heading(L("tags"))
                        ForEach(model.allTags, id: \.self) { tag in
                            row(.tag(tag), "number", model.items.filter { $0.tags.contains(tag) }.count)
                        }
                    }
                }.padding(.bottom, 12)
            }.scrollIndicators(.hidden)
            row(.trash, "trash", model.trashedItems.count)
            Divider().padding(.horizontal, 8).padding(.vertical, 9)
            HStack(spacing: 0) {
                Button { model.openSettings(.library) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "internaldrive").font(.system(size: 16)).frame(width: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("local.storage")).font(Design.value)
                            Text(String(format: L("folder.count"), model.preferences.folders.count))
                                .foregroundStyle(Design.secondary).font(.system(size: 11))
                        }
                        Spacer(minLength: 0)
                    }
                }.buttonStyle(WorkspaceButton(height: 50, inset: 8)).help(L("manage.folders"))
                WorkspaceIcon(symbol: "gearshape", hint: L("settings")) { model.openSettings(.general) }
            }
        }.padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 12)
            .background(Design.sidebarSurface)
    }
}

struct LibrarySearch: View {
    @Binding var query: String
    let compact: Bool
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Design.secondary)
            TextField(L(compact ? "desk.find" : "desk.search"), text: $query).textFieldStyle(.plain).focused($focused)
                .onExitCommand { if query.isEmpty { focused = false } else { query = "" } }
            if query.isEmpty {
                Button { focused = true } label: {
                    Text("⌘F").font(.system(size: 11, weight: .medium)).foregroundStyle(Design.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Design.divider))
                }.buttonStyle(.plain).keyboardShortcut("f")
            } else {
                WorkspaceIcon(symbol: "xmark.circle.fill", hint: L("filter.reset")) { query = "" }
            }
        }.padding(.horizontal, 11).frame(height: 36).background(Design.preview, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(focused ? Design.accent : .clear))
            .contentShape(Rectangle()).onTapGesture { focused = true }
    }
}
