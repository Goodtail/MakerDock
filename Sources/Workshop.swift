import SwiftUI
import PlateShelfCore
import UniformTypeIdentifiers

struct WorkshopProject: Identifiable {
    let id = UUID()
    let source: ShelfItem?
}

struct Workshop: View {
    @ObservedObject var model: LibraryViewModel
    let project: WorkshopProject
    @StateObject private var client = WorkshopClient()
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var directory: URL?
    @State private var recent: [URL] = []
    @State private var turns: [WorkshopTurn] = []
    @State private var original: [PrintMesh] = []
    @State private var preview: [PrintMesh] = []
    @State private var revision = UUID()
    @State private var selected: Int?
    @State private var target: Int?
    @State private var settings: ProcessValues?
    @State private var baseline: ProcessValues?
    @State private var draft = ShapeDraft()
    @State private var editing = false
    @State private var message = ""
    @State private var image: URL?
    @State private var search = false
    @State private var saving = false
    @State private var loading = true
    @State private var savedURL: URL?
    @State private var issue: String?
    @State private var renderTask: Task<Void, Never>?
    @State private var rendering = false
    private var locked: Bool { saving || loading || client.busy }
    private var selectionText: String? {
        guard let selected, preview.indices.contains(selected) else { return nil }
        let part = preview[selected], b = part.bounds
        return "\(selected + 1) · \(part.name.prefix(64)) · \(meshDimensions(b.max - b.min))"
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Label(L("workshop.title"), systemImage: "cube.transparent").font(.title3.bold())
                TextField(L("workshop.name"), text: $title).textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 32).background(Design.preview, in: RoundedRectangle(cornerRadius: 9))
                    .disabled(directory != nil || project.source != nil || locked)
                if project.source == nil, directory == nil, !recent.isEmpty {
                    Menu(L("workshop.reopen")) {
                        ForEach(recent, id: \.self) { folder in
                            Button(folder.lastPathComponent.components(separatedBy: " ◆ ").first ?? folder.lastPathComponent) {
                                do {
                                    let path = try LibraryViewModel.child("Workshop", under: folder)
                                    try loadConversation(path)
                                    title = folder.lastPathComponent.components(separatedBy: " ◆ ").first ?? "Model"
                                    directory = path
                                } catch { issue = error.localizedDescription }
                            }
                        }
                    }.fixedSize()
                }
                if let directory {
                    Button { NSWorkspace.shared.open(directory) } label: { Image(systemName: "folder") }
                }
                if client.signedIn { Label("Codex", systemImage: "checkmark.circle").foregroundStyle(.secondary) }
                else { Button(L("workshop.login")) { Task { await client.check(login: true) } }.disabled(client.busy) }
                Button(L("done")) { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
            }.padding(.horizontal, 20).padding(.vertical, 13)
            Divider()
            HStack(spacing: 0) {
                geometry.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                chat.padding(18).frame(width: 356).background(Design.sidebarSurface)
            }
            if let error = issue ?? client.error {
                HStack {
                    Text(error).lineLimit(3).foregroundStyle(.orange).textSelection(.enabled)
                    Spacer()
                    Button { issue = nil; client.error = nil } label: { Image(systemName: "xmark") }
                }.padding(12)
            }
        }.frame(width: 926, height: 642).background(Design.canvas).foregroundStyle(Design.ink)
            .task { await prepare() }
            .onChange(of: settings) { _ in savedURL = nil }
            .onChange(of: draft) { _ in render() }
            .onDisappear { client.cancel(); renderTask?.cancel() }
    }

    private var geometry: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                ModelStage()
                if loading { ProgressView() }
                else if !preview.isEmpty { MeshScene(parts: preview, selected: $selected).id(revision) }
                else { Text(L("mesh.failed")) }
            }.clipShape(RoundedRectangle(cornerRadius: 18))
            HStack {
                Text(selectionText ?? L("mesh.help")).lineLimit(1).font(.callout)
                Spacer()
                if selected != nil, !original.isEmpty {
                    Button(L("workshop.resize")) { resize() }
                        .disabled(locked || (editing && draft.kind != .resize))
                }
            }
            HStack {
                ForEach([ShapeDraft.Kind.box, .cylinder, .tray], id: \.self) { kind in
                    Button(L("workshop." + kind.rawValue)) {
                        selected = nil; target = nil; editing = true; draft = ShapeDraft(kind: kind); render()
                    }.buttonStyle(WorkspaceButton(kind: editing && draft.kind == kind ? .selected : .quiet))
                }
                Spacer()
                Button(L("workshop.reset")) {
                    editing = false; selected = nil; target = nil; settings = baseline
                    renderTask?.cancel(); rendering = false; preview = original; revision = UUID(); savedURL = nil
                }.disabled(original.isEmpty)
            }.disabled(locked)
            if editing {
                HStack {
                    field("X", $draft.x)
                    field("Y", $draft.y)
                    field("Z", $draft.z)
                    if draft.kind == .tray { field(L("workshop.wall"), $draft.wall) }
                    Text("mm").foregroundStyle(.secondary)
                }.disabled(locked)
            }
            if !editing, let values = Binding($settings) {
                HStack {
                    Text(L("workshop.layer"))
                    TextField("mm", value: values.layer, format: .number).frame(width: 55)
                    Text(L("workshop.walls"))
                    TextField("", value: values.walls, format: .number).frame(width: 42)
                    Text(L("workshop.infill"))
                    TextField("%", value: values.infill, format: .number).frame(width: 44)
                    Text("%")
                }.textFieldStyle(.roundedBorder).disabled(locked)
            }
            Text(L(!editing && settings != nil ? "workshop.processHint" : "workshop.exportHint")).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("workshop.save")) { Task { await save(open: false) } }.buttonStyle(WorkspaceButton(kind: .outline))
                Button(L("studio.open")) { Task { await save(open: true) } }.buttonStyle(WorkspaceButton(kind: .primary))
                Spacer()
                Button { Task { await upload() } } label: { Label("MakerWorld", systemImage: "square.and.arrow.up") }
                    .buttonStyle(WorkspaceButton()).help(L("workshop.upload"))
            }.disabled(locked || rendering || preview.isEmpty || (editing ? !draft.valid : settings?.valid == false))
            if let savedURL {
                Button { NSWorkspace.shared.activateFileViewerSelecting([savedURL]) } label: {
                    Label(savedURL.lastPathComponent, systemImage: "checkmark.circle")
                }.buttonStyle(.link)
            }
        }
    }

    private func field(_ name: String, _ value: Binding<Float>) -> some View {
        HStack(spacing: 4) {
            Text(name)
            TextField(name, value: value, format: .number.precision(.fractionLength(0...2)))
                .textFieldStyle(.roundedBorder).frame(minWidth: 46)
        }
    }

    private func suggestion(_ name: String, symbol: String, prompt: String, online: Bool) -> some View {
        Button {
            message = L(prompt)
            search = online
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Design.secondary).frame(width: 18)
                Text(L(name))
                Spacer()
                Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(Design.secondary)
            }
        }.buttonStyle(WorkspaceButton(kind: .outline, height: 40)).disabled(saving || loading)
    }

    private var chat: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("desk.chat"), systemImage: "bubble.left.and.text.bubble.right").font(Design.heading)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if turns.isEmpty {
                            VStack(alignment: .leading, spacing: 9) {
                                Image(systemName: "cube.transparent").font(.system(size: 32, weight: .light)).foregroundStyle(Design.accent)
                                Text(L("desk.newchat")).font(.system(size: 22, weight: .semibold)).tracking(-0.5).padding(.bottom, 9)
                                suggestion("desk.tray", symbol: "tray", prompt: "desk.trayPrompt", online: false)
                                suggestion("desk.models", symbol: "globe", prompt: "desk.modelPrompt", online: true)
                            }.padding(.top, 46)
                        }
                        ForEach(turns) { turn in
                            VStack(alignment: .leading, spacing: 7) {
                                if let selection = turn.selection { Text(selection).font(.caption).foregroundStyle(.secondary) }
                                if turn.image != nil { Image(systemName: "photo") }
                                Text(turn.question).textSelection(.enabled).padding(12)
                                    .background(Design.selection, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 24).padding(.bottom, 7)
                                Text(turn.reply.message).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                ForEach(turn.reply.candidates ?? [], id: \.url) { result in
                                    if let page = result.page {
                                        Button { dismiss(); model.showMakerWorld(page) } label: {
                                            Label(result.title, systemImage: "arrow.up.right").lineLimit(2)
                                        }.buttonStyle(.link)
                                    }
                                }
                                if let proposal = turn.reply.settings, !editing, settings != nil {
                                    Button(L("workshop.apply") + " · " + String(format: "%.2f mm · %d · %d%%", proposal.layer, proposal.walls, proposal.infill)) { settings = proposal }.disabled(locked)
                                }
                                if let shape = turn.reply.shape {
                                    Button(L("workshop.apply") + " · " + meshDimensions(shape.dimensions)) { apply(shape) }
                                        .disabled(locked)
                                }
                            }.id(turn.id)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }.onChange(of: turns.count) { _ in if let id = turns.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
            }
            if let selectionText { Label(selectionText, systemImage: "scope").lineLimit(1).font(.caption) }
            if let image {
                HStack {
                    Label(image.lastPathComponent, systemImage: "photo").lineLimit(1)
                    Button { self.image = nil } label: { Image(systemName: "xmark") }
                }
            }
            VStack(alignment: .leading) {
                TextField(L("workshop.prompt"), text: $message, axis: .vertical)
                    .lineLimit(2...5).textFieldStyle(.plain).disabled(locked)
                HStack {
                    WorkspaceIcon(symbol: "paperclip", hint: L("desk.attach")) { attach() }.disabled(locked)
                    Button { search.toggle() } label: { Label("MakerWorld", systemImage: "globe") }
                        .buttonStyle(WorkspaceButton(kind: search ? .accent : .outline, height: 28))
                        .accessibilityAddTraits(search ? .isSelected : []).disabled(locked)
                    Spacer()
                    if client.busy {
                        ProgressView().controlSize(.small)
                        Button { client.cancel() } label: { Image(systemName: "stop.fill") }
                    } else {
                        Button { Task { await send() } } label: { Image(systemName: "arrow.up").frame(width: 18) }
                            .buttonStyle(WorkspaceButton(kind: .primary, height: 32, inset: 7)).keyboardShortcut(.return, modifiers: .command)
                            .disabled(locked || !client.signedIn || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }.padding(12).background(Design.canvas, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Design.divider))
            Text(L("workshop.privacy")).font(.caption).foregroundStyle(Design.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func prepare() async {
        title = project.source?.title ?? ""
        if let item = project.source {
            do {
                let folder = try projectFolder()
                try loadConversation(folder)
                let url = model.fileURL(item)
                baseline = await Task.detached { try? ProcessValues.read(url) }.value
                settings = baseline
                original = try await Task.detached { try PrintMesh.read(url) }.value
                preview = original
            } catch { issue = error.localizedDescription }
        } else {
            let root = model.preferences.projectsPath.isEmpty ? model.rootURL.appendingPathComponent("Projects") : URL(fileURLWithPath: model.preferences.projectsPath)
            recent = await Task.detached {
                let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? []
                return folders.filter {
                    $0.lastPathComponent.contains(" ◆ ") && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false &&
                    FileManager.default.fileExists(atPath: $0.appendingPathComponent("Workshop/Conversation.json").path)
                }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            }.value
            editing = true
            preview = (try? draft.render([], selection: nil)) ?? []
        }
        loading = false
        await client.check()
    }

    private func loadConversation(_ folder: URL) throws {
        let file = folder.appendingPathComponent("Conversation.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let flags = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard flags.isRegularFile == true, flags.isSymbolicLink == false, (flags.fileSize ?? Int.max) < 16_000_000 else { throw CocoaError(.fileReadUnknown) }
        turns = try JSONDecoder().decode([WorkshopTurn].self, from: Data(contentsOf: file))
    }

    private func projectFolder() throws -> URL {
        if let directory { return directory }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ShelfError.message(L("workshop.name")) }
        let item = project.source ?? ShelfItem(id: project.id.uuidString, title: trimmed, filename: "", filePath: "")
        let folder = try LibraryViewModel.child("Workshop", under: model.projectDirectory(item))
        directory = folder
        return folder
    }

    private func resize() {
        guard let selected, original.indices.contains(selected) else { return }
        let bounds = original[selected].bounds, size = bounds.max - bounds.min
        target = selected
        editing = true
        draft = ShapeDraft(kind: .resize, x: size.x, y: size.y, z: size.z)
        render()
    }

    private func apply(_ shape: ShapeDraft) {
        if shape.kind == .resize {
            guard let selected, original.indices.contains(selected), !editing || draft.kind == .resize else {
                issue = L("workshop.select"); return
            }
            target = selected
        } else { selected = nil; target = nil }
        editing = true
        draft = shape
        render()
    }

    private func render() {
        renderTask?.cancel()
        savedURL = nil
        guard editing else { rendering = false; return }
        let shape = draft, data = original, part = target
        rendering = true
        renderTask = Task {
            do {
                try await Task.sleep(nanoseconds: 120_000_000)
                let result = try await Task.detached { try shape.render(data, selection: part) }.value
                guard !Task.isCancelled else { return }
                preview = result; revision = UUID(); rendering = false; issue = nil
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription; rendering = false; preview = [] }
            }
        }
    }

    private func attach() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png]
        if panel.runModal() == .OK { image = panel.url }
    }

    private func send() async {
        do {
            let folder = try projectFolder()
            issue = nil
            var copy: URL?
            if let image {
                guard (try image.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 12_000_000 else { throw CocoaError(.fileReadTooLarge) }
                let images = try LibraryViewModel.child("Images", under: folder)
                let url = images.appendingPathComponent(UUID().uuidString + "." + image.pathExtension)
                try FileManager.default.copyItem(at: image, to: url)
                copy = url
            }
            let part = selectionText
            let printer = model.preferences.printerPreset
            let materials = project.source?.materials.joined(separator: ",") ?? ""
            var context = "Model \(title.prefix(180)), printer \(printer.prefix(120)), materials \(materials.prefix(128)), parts \(preview.count), selected \(part ?? "none"), draft \(editing ? draft.kind.rawValue + " " + meshDimensions(draft.dimensions) : "original")"
            if !editing, let settings {
                context += ", layer mm " + String(settings.layer) + ", walls " + String(settings.walls) + ", infill percent " + String(settings.infill)
            }
            let question = String(message.prefix(5000))
            let reply = try await client.ask(question, context: context, turns: turns, image: copy, search: search)
            let turn = WorkshopTurn(question: question, reply: reply, image: copy?.lastPathComponent, selection: part)
            try JSONEncoder().encode(turns + [turn]).write(to: folder.appendingPathComponent("Conversation.json"), options: .atomic)
            turns.append(turn)
            message = ""; image = nil
        } catch { issue = error.localizedDescription }
    }

    private func save(open: Bool) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            issue = nil
            if savedURL == nil {
                let folder = try projectFolder()
                let versions = try LibraryViewModel.child("Versions", under: folder)
                let label = ShelfItem.cleanStem(title)
                var n = 1
                var output = versions.appendingPathComponent("\(label) v\(n).3mf")
                while FileManager.default.fileExists(atPath: output.path) {
                    n += 1
                    output = versions.appendingPathComponent("\(label) v\(n).3mf")
                }
                let file = output, parts = preview
                if let source = project.source, !editing, let settings {
                    let archive = model.fileURL(source)
                    try await Task.detached { try settings.copy(archive, to: file) }.value
                } else {
                    try await Task.detached { try PrintMesh.write(parts, title: label, to: file) }.value
                }
                savedURL = file
            }
            guard let file = savedURL, let repository = model.repository else { throw ShelfError.message(L("library.unavailable")) }
            let result = try await repository.importFile(at: file, projectOrigin: file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().lastPathComponent)
            await model.reload()
            if open { model.openInStudio(result.item) }
        } catch { issue = error.localizedDescription }
    }

    private func upload() async {
        await save(open: false)
        guard issue == nil, let savedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([savedURL])
        let address = MakerWorldBrowserPolicy.home.appendingPathComponent("my/models/publish")
        var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
        parts?.queryItems = [URLQueryItem(name: "type", value: "original")]
        if let url = parts?.url { dismiss(); model.showMakerWorld(url) }
    }
}
