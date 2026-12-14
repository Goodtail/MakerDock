import SwiftUI
import PlateShelfCore
import UniformTypeIdentifiers

struct WorkshopProject: Identifiable {
    let id = UUID()
    var source: ShelfItem?
    var directory: URL?
    var separate = false
}

extension Binding where Value == ProcessValues? {
    // SwiftUI can still read and commit text fields as their view is removed.
    // Keep those reads valid without letting a late commit edit the next model.
    func forCurrentPreview(_ revision: Binding<UUID>) -> Binding<ProcessValues>? {
        guard let snapshot = wrappedValue else { return nil }
        let owner = revision.wrappedValue
        return Binding<ProcessValues>(
            get: { revision.wrappedValue == owner ? (self.wrappedValue ?? snapshot) : snapshot },
            set: { newValue in
                guard revision.wrappedValue == owner, self.wrappedValue != nil else { return }
                self.wrappedValue = newValue
            }
        )
    }
}

struct Workshop: View {
    @ObservedObject var model: LibraryViewModel
    let project: WorkshopProject
    @StateObject private var client = WorkshopClient()
    @State private var title = ""
    @State private var attachment: ShelfItem?
    @State private var surface: SurfacePoint?
    @State private var fusionDrafts = [UUID]()
    @State private var runningPlan = false
    private var meshKey: String {
        if let draftID = fusionDrafts.last { return draftID.uuidString }
        if editing { return "resize-\(target ?? -1)-\(draft.dimensions)" }
        if let p = appliedPocket { return "recess-\(p.width)-\(p.depth)" }
        return "original"
    }
    @State private var pocket: InsertPocket?
    @State private var appliedPocket: PocketProposal?
    @State private var fusionEndpoint = FusionWorkshop.endpoint(nil)
    @State private var hasFusion = false
    @State private var showingSection = false
    @State private var choosingRecent = false
    @State private var attaching = false
    @State private var pendingPage: URL?
    @State private var manualWidth: Float = 0
    @State private var manualDepth: Float = 0
    @State private var directory: URL?
    @State private var modeling = false
    @State private var choice = WorkshopChoice()
    @State private var answering = false
    @State private var dirty = false
    @State private var readOnly = false
    @State private var autosave: Task<Void, Never>?
    @State private var interrupted = false
    @State private var ready = false
    @State private var lastSaved: WorkshopSession?
    @FocusState private var composing: Bool
    @State private var turns: [WorkshopTurn] = []
    @State private var original: [PrintMesh] = []
    @State private var preview: [PrintMesh] = []
    @State private var revision = UUID()
    @State private var selected: Int?
    @State private var target: Int?
    @State private var settings: ProcessValues?
    @State private var baseline: ProcessValues?
    @State private var draft = ShapeDraft()
    @State private var assembled = false
    @State private var angle: Float = 65
    private var hasLid: Bool { editing && draft.kind == .tray && draft.style != .open && preview.count == 2 }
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
    private var locked: Bool { runningPlan || saving || loading || answering || readOnly || attaching }
    private var selectionText: String? {
        guard let selected, preview.indices.contains(selected) else { return nil }
        let part = preview[selected], b = part.bounds
        return "\(selected + 1) · \(part.name.prefix(64)) · \(meshDimensions(b.max - b.min))"
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { proxy in
                let split = proxy.size.width >= 900
                HStack(spacing: 0) {
                    if !modeling || split {
                        chat.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if modeling {
                        if split { Divider() }
                        geometry.padding(18).frame(width: split ? max(498, proxy.size.width * 0.48) : proxy.size.width)
                            .frame(maxHeight: .infinity).background(Design.sidebarSurface)
                    }
                }.frame(width: proxy.size.width, height: proxy.size.height)
            }
            if let error = issue ?? client.error {
                HStack {
                    Image(systemName: "exclamationmark.circle")
                    Text(error).lineLimit(3).textSelection(.enabled)
                    Spacer()
                    WorkspaceIcon(symbol: "xmark", hint: L("done")) { issue = nil; client.error = nil }
                }.foregroundStyle(Design.warning).padding(.horizontal, 18).padding(.bottom, 8)
            }
        }.background(Design.canvas).foregroundStyle(Design.ink)
            .task { await prepare() }
            .task { await probeFusion() }
            .sheet(isPresented: $showingSection) {
                if let pocket {
                    PocketSection(original: pocket, proposed: PocketProposal(width: manualWidth, depth: manualDepth))
                }
            }
            .sheet(isPresented: $choosingRecent) {
                RecentWorkshopFiles(model: model) { file in
                    choosingRecent = false
                    Task { await attachItem(file) }
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard !locked, urls.count == 1, let url = urls.first else { return false }
                if url.isFileURL { accept(url) }
                else if !WorkshopFiles.links(url.absoluteString).isEmpty { message += " " + url.absoluteString }
                else { return false }
                return true
            }
            .task { await client.loadModels() }
            .onChange(of: choice) { _ in changed() }
            .onChange(of: settings) { _ in savedURL = nil; changed() }
            .onChange(of: draft) { _ in if !loading { render() }; changed() }
            .onChange(of: editing) { _ in changed() }
            .onChange(of: message) { _ in pendingPage = nil; changed() }
            .onChange(of: title) { _ in changed() }
            .onChange(of: image) { _ in changed() }
            .onChange(of: search) { _ in changed() }
            .onChange(of: surface) { _ in changed() }
            .onChange(of: selected) { _ in changed() }
            .onChange(of: modeling) { _ in changed() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in flush() }
            .onDisappear {
                flush()
                ready = false
                client.cancel()
                renderTask?.cancel()
            }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "cube.transparent").font(.system(size: 18, weight: .medium)).foregroundStyle(Design.accent)
            TextField(L("chat.new"), text: $title).textFieldStyle(.plain)
                .font(.system(size: 16, weight: .semibold)).help(L("chat.name")).disabled(locked)
            if let directory {
                if !dirty && !answering && !readOnly && !loading {
                    Image(systemName: "checkmark.circle").foregroundStyle(Design.secondary)
                        .help(L("chat.saved")).accessibilityLabel(L("chat.saved"))
                }
                WorkspaceIcon(symbol: "folder", hint: L("chat.open")) { NSWorkspace.shared.open(directory) }
            }
            if !client.signedIn && !client.busy && !readOnly {
                Button(L("workshop.login")) { Task { await client.check(login: true); await client.refreshModels() } }
                    .buttonStyle(WorkspaceButton(kind: .outline))
            }
            Button { modeling.toggle() } label: {
                Label(L(modeling ? "chat.hide" : "chat.model"), systemImage: modeling ? "sidebar.right" : "cube")
            }.buttonStyle(WorkspaceButton(kind: modeling ? .selected : .outline)).disabled(readOnly)
        }.padding(.horizontal, 22).padding(.vertical, 15)
    }

    private var geometry: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                ModelStage()
                if loading { ProgressView() }
                else if !preview.isEmpty {
                    MeshScene(parts: hasLid && assembled ? draft.assembled(preview, degrees: 0) : preview, selected: $selected,
                              hinge: hasLid && assembled && draft.style == .hinged ? draft.hingeAxis : nil, angle: angle,
                              surface: attachment == nil || (editing && draft.kind != .resize) ? nil : $surface)
                        .id(revision.uuidString + String(assembled))
                        .allowsHitTesting(!locked && !rendering)
                }
                else { Text(L("edit.empty")).foregroundStyle(Design.secondary) }
            }.clipShape(RoundedRectangle(cornerRadius: 18))
            HStack {
                if let surface {
                    Text(surface.label).monospacedDigit().lineLimit(1).font(.caption)
                    Button { self.surface = nil } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).disabled(locked)
                } else {
                    Text(attachment != nil ? L("cad.pick") : (selectionText ?? L("mesh.help"))).lineLimit(1).font(.callout)
                }
                Spacer()
                if selected != nil, !original.isEmpty, fusionDrafts.isEmpty {
                    Button(L("workshop.resize")) { resize() }
                        .disabled(locked || (editing && draft.kind != .resize))
                }
            }
            HStack {
                if !fusionDrafts.isEmpty {
                    Button { Task { await undoFusion() } } label: { Label(L("cad.undo"),systemImage:"arrow.uturn.backward") }
                }
                if attachment == nil {
                    ForEach([ShapeDraft.Kind.box, .cylinder, .tray], id: \.self) { kind in
                        Button(L("workshop." + kind.rawValue)) {
                            selected = nil; target = nil; editing = true; draft = ShapeDraft(kind: kind); render()
                        }.buttonStyle(WorkspaceButton(kind: editing && draft.kind == kind ? .selected : .quiet))
                    }
                } else {
                    Menu {
                        ForEach(preview.indices,id:\.self) { index in
                            Button("#\(index+1) · " + preview[index].name) { selected = index; surface = nil }
                        }
                    } label: {
                        Text(selectionText ?? L("mesh.help")).lineLimit(1).font(.caption)
                    }.menuStyle(.borderlessButton).fixedSize(horizontal: false,vertical: true)
                }
                Spacer()
                Button(L("workshop.reset")) {
                    fusionDrafts = []; surface = nil
                    editing = false; selected = original.count == 1 ? 0 : nil; target = nil; settings = baseline; appliedPocket = nil
                    if let pocket { manualWidth = pocket.width; manualDepth = pocket.height }
                    changed()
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
            if editing && draft.kind == .tray { caseControls }
            if !editing, fusionDrafts.isEmpty, let pocket {
                DisclosureGroup(L("edit.pocket")) {
                    HStack {
                        field("Ø", $manualWidth)
                        field("↕", $manualDepth)
                        Button(L("workshop.apply")) { Task { await applyPocket(PocketProposal(width: manualWidth, depth: manualDepth), fusion: false) } }
                    }.disabled(locked)
                    HStack {
                        Text(PocketProposal(width: pocket.width, depth: pocket.height).label + (appliedPocket.map { " → " + $0.label } ?? ""))
                            .font(.caption).foregroundStyle(Design.secondary).textSelection(.enabled)
                        Spacer()
                        Button(L("edit.section")) { showingSection = true }.buttonStyle(.link)
                        Button("Fusion") {
                            Task { await applyPocket(PocketProposal(width: manualWidth, depth: manualDepth), fusion: true) }
                        }.disabled(locked)
                    }
                }
            }
            if !editing, fusionDrafts.isEmpty, appliedPocket == nil, let values = $settings.forCurrentPreview($revision) {
                HStack {
                    Text(L("workshop.layer"))
                    TextField("mm", value: values.layer, format: .number).frame(width: 55)
                    Text(L("workshop.walls"))
                    TextField("", value: values.walls, format: .number).frame(width: 42)
                    Text(L("workshop.infill"))
                    TextField("%", value: values.infill, format: .number).frame(width: 44)
                    Text("%")
                }.id(revision).textFieldStyle(.roundedBorder).disabled(locked)
            }
            Text(L(!fusionDrafts.isEmpty ? "cad.export" : appliedPocket != nil ? "edit.preserve" : (!editing && settings != nil ? "workshop.processHint" : "workshop.exportHint"))).font(.caption).foregroundStyle(.secondary)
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

    private var caseControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Picker(L("case.lid"), selection: Binding(get: { draft.style }, set: {
                    draft.lid = $0
                    selected = nil
                    assembled = false
                })) {
                    ForEach(ShapeDraft.Lid.allCases, id: \.self) { style in
                        Text(L("case." + style.rawValue)).tag(style)
                    }
                }.pickerStyle(.segmented)
                if draft.style != .open {
                    field(L("case.gap"), Binding(get: { draft.gap }, set: { draft.clearance = $0 }))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            HStack {
                if draft.valid {
                    Text(L("case.cavity") + "  " + meshDimensions(draft.inside)).font(.caption).foregroundStyle(Design.secondary)
                }
                Spacer()
                if hasLid {
                    Button(L(assembled ? "case.layout" : "case.assembly")) { assembled.toggle() }
                        .buttonStyle(WorkspaceButton(kind: .accent, height: 26))
                }
            }
            if hasLid && assembled && draft.style == .hinged {
                HStack {
                    Slider(value: $angle, in: 0...90, step: 1) { Text(L("case.angle")) }
                    Text("\(Int(angle))°").monospacedDigit().frame(width: 35)
                }
            }
            if draft.style != .open {
                Text(L(draft.style == .hinged ? "case.pin" : "case.fit")).font(.caption).foregroundStyle(Design.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.disabled(locked)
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
            composing = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Design.secondary).frame(width: 18)
                Text(L(name))
                Spacer()
                Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(Design.secondary)
            }
        }.buttonStyle(WorkspaceButton(kind: .outline, height: 40)).disabled(saving || loading)
    }

    private var welcome: some View {
        VStack(spacing: 20) {
            Image(systemName: "cube.transparent").font(.system(size: 42, weight: .light)).foregroundStyle(Design.accent)
            Text(L("chat.welcome")).font(.system(size: modeling ? 24 : 32, weight: .semibold)).tracking(-0.8)
        }.padding(.bottom, 12)
    }

    private var chat: some View {
        VStack(spacing: 14) {
            if turns.isEmpty && !answering && attachment == nil {
                Spacer()
                welcome
            } else {
                transcript
            }
            composer
            if turns.isEmpty && !answering && attachment == nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { suggestions }.fixedSize()
                    VStack(spacing: 7) { suggestions }
                }
                Spacer()
            }
            Text(L("workshop.privacy")).font(.caption).foregroundStyle(Design.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 24).padding(.bottom, 18).frame(maxWidth: 790)
    }

    @ViewBuilder private var suggestions: some View {
        suggestion("desk.tray", symbol: "tray", prompt: "desk.trayPrompt", online: false)
        suggestion("desk.models", symbol: "globe", prompt: "desk.modelPrompt", online: true)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    ForEach(turns) { turn in
                        VStack(alignment: .leading, spacing: 7) {
                            if let selection = turn.selection { Text(selection).font(.caption).foregroundStyle(.secondary) }
                            if let url = WorkshopSession.image(turn.image, in: directory) {
                                ModelImage(url: url).frame(width: 144, height: 108).frame(maxWidth: .infinity, alignment: .trailing)
                            }
                            Text(turn.question).textSelection(.enabled).padding(12)
                                .background(Design.selection, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 24).padding(.bottom, 7)
                            Label("MakerDock", systemImage: "cube.transparent").font(.system(size: 13, weight: .semibold)).foregroundStyle(Design.accent)
                            Text(turn.reply.message).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            ForEach(turn.reply.candidates ?? [], id: \.url) { result in
                                if let page = result.page {
                                    Button { model.showMakerWorld(page) } label: {
                                        Label(result.title, systemImage: "arrow.up.right").lineLimit(2)
                                    }.buttonStyle(.link)
                                }
                            }
                            if let plan = turn.reply.fusion, let source = attachment, source.id == turn.sourceID,
                               turn.meshKey == meshKey {
                                FusionPlanCard(plan:plan) { Task { await applyFusion(plan, key:turn.meshKey) } }
                                    .disabled(locked || rendering)
                            }
                            if let plan = turn.reply.pocket, fusionDrafts.isEmpty, turn.sourceID == attachment?.id, !editing, pocket != nil {
                                HStack {
                                    Button(L("workshop.apply") + " · " + plan.label) { Task { await applyPocket(plan, fusion: false) } }
                                    Button("Fusion") { Task { await applyPocket(plan, fusion: true) } }
                                }.disabled(locked)
                            }
                            if let proposal = turn.reply.settings, fusionDrafts.isEmpty, !editing, settings != nil, turn.sourceID == attachment?.id, appliedPocket == nil {
                                Button(L("workshop.apply") + " · " + String(format: "%.2f mm · %d · %d%%", proposal.layer, proposal.walls, proposal.infill)) { modeling = true; settings = proposal }.disabled(locked)
                            }
                            if let shape = turn.reply.shape, fusionDrafts.isEmpty, turn.sourceID == attachment?.id {
                                Button { modeling = true; apply(shape) } label: {
                                    Label(L("workshop.apply") + (shape.style == .open ? "" : " · " + L("case." + shape.style.rawValue)) + " · " + meshDimensions(shape.dimensions), systemImage: "cube")
                                }.buttonStyle(WorkspaceButton(kind: .accent)).disabled(locked)
                            }
                        }.id(turn.id)
                    }
                    if answering {
                        Text(message).padding(12).background(Design.selection, in: RoundedRectangle(cornerRadius: 16))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        HStack { ProgressView().controlSize(.small); Text(L("chat.wait")).foregroundStyle(Design.secondary) }
                    }
                    Color.clear.frame(height: 1).id("end")
                }.font(.system(size: 15)).padding(.horizontal, 8).padding(.top, 24)
            }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: answering) { _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: turns.count) { _ in proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if runningPlan { HStack { ProgressView().controlSize(.small); Text(L("cad.working")) } }
            if attaching { ProgressView().controlSize(.small) }
            if let attachment {
                HStack {
                    ModelImage(url: model.imageURL(attachment)).frame(width: 38, height: 38)
                    VStack(alignment: .leading) {
                        Text(attachment.readableName).lineLimit(1).truncationMode(.middle)
                        Text("\(original.count) " + L("edit.parts"))
                            .font(.caption).foregroundStyle(Design.secondary)
                    }
                    Spacer()
                    Button(hasFusion ? "Fusion MCP" : "Fusion") { Task { await openFusion() } }.disabled(locked)
                    WorkspaceIcon(symbol: "xmark", hint: L("edit.detach")) { detachFile() }.disabled(locked)
                }.padding(8).background(Design.selection, in: RoundedRectangle(cornerRadius: 11))
            }
            if let pendingPage {
                Button(L("edit.chooseProfile")) { openDownload(pendingPage) }
            }
            if interrupted { Text(L("chat.recovered")).font(.caption).foregroundStyle(Design.warning) }
            if let selectionText { Label(surface?.label ?? selectionText, systemImage: "scope").lineLimit(1).font(.caption) }
            if let image {
                HStack {
                    ModelImage(url: image).frame(width: 72, height: 56)
                    Button { self.image = nil } label: { Image(systemName: "xmark") }
                }
            }
            VStack(alignment: .leading) {
                TextField(L("workshop.prompt"), text: answering ? .constant("") : $message, axis: .vertical)
                    .font(.system(size: 15)).lineLimit(2...5).textFieldStyle(.plain).disabled(locked)
                    .focused($composing).padding(.horizontal, 6).padding(.top, 5)
                    .onSubmit { if canSend { Task { await send() } } }
                HStack {
                    WorkspaceIcon(symbol: "paperclip", hint: L("edit.attach")) { attach() }.disabled(locked)
                    Button(L("edit.recent")) { choosingRecent = true }.buttonStyle(WorkspaceButton(kind: .quiet, height: 28)).disabled(locked)
                    Button { search.toggle() } label: { Label(L("edit.search"), systemImage: "globe") }
                        .buttonStyle(WorkspaceButton(kind: search ? .accent : .outline, height: 28))
                        .accessibilityAddTraits(search ? .isSelected : []).disabled(locked)
                    Spacer()
                    if answering {
                        WorkspaceIcon(symbol: "stop.fill", hint: L("chat.stop")) { client.cancel() }
                    } else {
                        Button { Task { await send() } } label: { Image(systemName: "arrow.up").frame(width: 18) }
                            .buttonStyle(WorkspaceButton(kind: .primary, height: 32, inset: 7)).keyboardShortcut(.return, modifiers: .command)
                            .disabled(!canSend).help(L("chat.send") + " (⌘↩)").accessibilityLabel(L("chat.send"))
                    }
                }
            }.padding(12).background(Design.canvas, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(composing ? Design.accent.opacity(0.75) : Design.divider))
                .shadow(color: .black.opacity(0.07), radius: 10, y: 4)
            WorkshopModelPicker(client: client, choice: $choice)
                .disabled(locked).padding(.leading, 8)
            if !client.loadingModels && (try? choice.arguments(in: client.models)) == nil {
                Text(L("chat.pickAgain")).font(.caption).foregroundStyle(Design.warning)
            } else if client.modelListFailed {
                Text(L("chat.noModels")).font(.caption).foregroundStyle(Design.secondary)
            }
        }
    }

    private var canSend: Bool {
        !locked && !rendering && !client.busy && (!WorkshopFiles.links(message).isEmpty || (client.signedIn && !client.loadingModels && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
    }

    private func prepare() async {
        if model.workshopDownload?.chat == project.id { model.workshopDownload = nil }
        title = project.source?.title ?? ""
        directory = project.directory
        attachment = project.source
        editing = false
        modeling = project.source != nil
        do {
            if directory == nil, !project.separate, let source = project.source {
                let candidate = model.workshopRoot.appendingPathComponent(source.projectFolder).appendingPathComponent("Workshop")
                if FileManager.default.fileExists(atPath: candidate.path) {
                    directory = try projectFolder()
                }
            }
            var session: WorkshopSession?
            if let directory {
                session = try WorkshopSession.load(at: directory)
                if let record = session {
                    turns = record.turns
                    title = record.automaticTitle == true ? "" : record.title
                    choice = record.choice ?? WorkshopChoice()
                    message = record.composer
                    image = WorkshopSession.image(record.attachment, in: directory)
                    interrupted = record.interrupted
                    search = record.search
                    if record.sourceID != nil && project.source == nil { throw ShelfError.message(L("chat.unavailable")) }
                    if record.sourceID == nil || record.sourceID == project.source?.id {
                        if FileManager.default.fileExists(atPath: directory.appendingPathComponent(WorkshopSession.filename).path) {
                            modeling = record.modeling
                            editing = record.editing && (record.explicitGeometry == true || record.modeling || record.draft != ShapeDraft() || record.sourceID != nil)
                            appliedPocket = record.pocket
                            fusionDrafts = record.fusionDrafts ?? []
                            surface = record.surface
                            draft = record.draft
                            target = record.target
                        }
                    } else { throw ShelfError.message(L("chat.unavailable")) }
                }
            }
            if let item = project.source {
                let url = model.fileURL(item)
                baseline = await Task.detached { try? ProcessValues.read(url) }.value
                settings = session?.settings ?? baseline
                original = try await Task.detached { try PrintMesh.read(url) }.value
                await measurePocket()
                if original.count == 1 { selected = 0 }
            }
            guard !Task.isCancelled else { return }
            if let id = fusionDrafts.last, let directory, attachment != nil {
                preview = try await readSnapshot(id, in:directory)
                editing = false
            } else if editing {
                let shape = draft, data = original, part = target
                preview = (try? await Task.detached { try shape.render(data, selection: part) }.value) ?? []
                if preview.isEmpty { issue = L("workshop.invalid") }
            } else if let appliedPocket, let pocket {
                preview = [try pocket.resized(original[0], width: appliedPocket.width, depth: appliedPocket.depth)]
            } else { preview = original }
            if let index = session?.selected, preview.indices.contains(index) { selected = index }
        } catch { readOnly = true; modeling = false; issue = error.localizedDescription }
        guard !Task.isCancelled else { return }
        lastSaved = snapshot()
        ready = true
        loading = false
        if !readOnly { await client.check() }
    }

    private func projectFolder() throws -> URL {
        if let directory { return directory }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? snapshot().title : trimmed
        let item = (!project.separate ? attachment : nil) ?? ShelfItem(id: project.id.uuidString, title: name, filename: "", filePath: "")
        let folder = try LibraryViewModel.child("Workshop", under: model.projectDirectory(item))
        directory = folder
        return folder
    }

    private func changed() {
        guard ready, !loading, !readOnly else { return }
        guard !snapshot().matchesDraft(lastSaved) else { dirty = false; return }
        dirty = true
        autosave?.cancel()
        autosave = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if !Task.isCancelled { flush() }
        }
    }

    private func flush() {
        autosave?.cancel()
        guard dirty, ready, !readOnly else { return }
        do { try persist() }
        catch { model.errorMessage = error.localizedDescription }
    }

    private func snapshot() -> WorkshopSession {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeMessage = WorkshopFiles.draftText(message)
        let first = (turns.first?.question ?? safeMessage).trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? (first.isEmpty ? L("chat.new") : String(first.prefix(48))) : trimmed
        return WorkshopSession(title: name, sourceID: attachment?.id, turns: turns,
                                     composer: safeMessage, interrupted: answering || interrupted, search: search,
                                     draft: draft, editing: editing, target: target, selected: selected,
                                     settings: settings, modeling: modeling, attachment: image?.lastPathComponent, automaticTitle: trimmed.isEmpty, choice: choice, pocket: editing ? nil : appliedPocket, explicitGeometry: true,
                                     fusionDrafts: fusionDrafts.isEmpty ? nil : fusionDrafts, surface: surface)
    }

    private func persist() throws {
        guard !readOnly else { throw CocoaError(.fileWriteNoPermission) }
        let folder = try projectFolder()
        if let file = image, WorkshopSession.image(file.lastPathComponent, in: folder)?.path != file.path {
            guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 12_000_000 else {
                throw CocoaError(.fileReadTooLarge)
            }
            let images = try LibraryViewModel.child("Images", under: folder)
            let url = images.appendingPathComponent(UUID().uuidString + "." + file.pathExtension)
            try FileManager.default.copyItem(at: file, to: url)
            image = url
        }
        let record = snapshot()
        try record.write(to: folder)
        lastSaved = record
        dirty = false
        if model.workshop?.id == project.id, model.workshop?.source?.id != attachment?.id { model.workshop?.source = attachment }
        model.rememberChat(project, folder: folder, session: record)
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
        assembled = false
        draft = shape
        render()
    }

    private func render() {
        renderTask?.cancel()
        savedURL = nil
        guard editing else { rendering = false; return }
        surface = nil
        appliedPocket = nil
        let shape = draft, data = original, part = target
        rendering = true
        renderTask = Task {
            do {
                try await Task.sleep(nanoseconds: 120_000_000)
                let result = try await Task.detached { try shape.render(data, selection: part) }.value
                guard !Task.isCancelled else { return }
                if let selected, !result.indices.contains(selected) { self.selected = nil }
                preview = result; revision = UUID(); rendering = false; issue = nil
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription; rendering = false; preview = [] }
            }
        }
    }

    private func probeFusion(refresh: Bool = true) async {
        if refresh { fusionEndpoint = await WorkshopClient.fusionEndpoint() }
        do {
            _ = try await FusionWorkshop.run(endpoint: fusionEndpoint)
            hasFusion = true
        } catch { hasFusion = false }
    }

    private func prepareFusion() async {
        await probeFusion()
        guard !hasFusion, ready, let app = FusionHandoff.applicationURL(),
              NSRunningApplication.runningApplications(withBundleIdentifier: FusionHandoff.bundleIdentifier).isEmpty else { return }
        guard (try? await NSWorkspace.shared.openApplication(at: app, configuration: .init())) != nil else { return }
        for _ in 0..<35 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard ready, !Task.isCancelled else { return }
            await probeFusion(refresh:false)
            if hasFusion { break }
        }
    }

    private func openFusion() async {
        guard !locked, let file = attachment else { return }
        attaching = true
        defer { attaching = false }
        await prepareFusion()
        guard ready else { return }
        if hasFusion, let part = selected ?? (preview.count == 1 ? 0 : nil), preview.indices.contains(part),
           preview[part].vertices.count <= 60_000 {
            do {
                _ = try await FusionWorkshop.run(preview[part], endpoint: fusionEndpoint)
                issue = nil
            } catch { issue = error.localizedDescription }
        } else if appliedPocket == nil && fusionDrafts.isEmpty && !editing {
            model.openInFusion(file)
        } else { issue = L("edit.fusionError") }
    }

    private func readSnapshot(_ id: UUID, in folder: URL) async throws -> [PrintMesh] {
        let url = try LibraryViewModel.child("Drafts",under:folder).appendingPathComponent(id.uuidString + ".3mf")
        return try await Task.detached { try WorkshopFiles.read(url) }.value
    }

    private func applyFusion(_ plan: FusionPlan, key: String?) async {
        guard ready, !locked, !rendering, key == meshKey, let source = attachment else { return }
        runningPlan = true
        issue = nil
        defer { runningPlan = false }
        do {
            try persist()
            await prepareFusion()
            guard ready, model.workshop?.id == project.id else { return }
            guard hasFusion else { throw ShelfError.message(L("edit.fusionError")) }
            let edited = try await FusionWorkshop.edit(preview, plan:plan, endpoint:fusionEndpoint)
            guard ready, key == meshKey, source.id == attachment?.id, model.workshop?.id == project.id else { return }
            let id = UUID()
            let folder = try LibraryViewModel.child("Drafts",under:projectFolder())
            let previous = preview
            let seed = fusionDrafts.isEmpty && (editing || appliedPocket != nil) ? UUID() : nil
            let file = folder.appendingPathComponent(id.uuidString + ".3mf")
            let checked = try await Task.detached {
                if let seed {
                    try PrintMesh.write(previous,title:"Before Fusion",to:folder.appendingPathComponent(seed.uuidString + ".3mf"))
                }
                try PrintMesh.write(edited,title:"Fusion",to:file)
                let restored = try PrintMesh.read(file)
                guard restored.count == edited.count, zip(edited,restored).allSatisfy({
                    $0.indices == $1.indices && $0.vertices == $1.vertices
                }) else { throw ShelfError.message(L("cad.invalid")) }
                return restored
            }.value
            guard ready, model.workshop?.id == project.id else { return }
            if let seed { fusionDrafts.append(seed) }
            fusionDrafts.append(id)
            preview = checked
            settings = baseline
            editing = false
            target = nil
            appliedPocket = nil
            surface = nil
            selected = plan.targets.sorted().first.map { $0-1 }
            modeling = true
            revision = UUID()
            savedURL = nil
            dirty = true
            try persist()
        } catch { issue = error.localizedDescription }
    }

    private func undoFusion() async {
        guard !locked, let folder = directory, !fusionDrafts.isEmpty else { return }
        runningPlan = true
        defer { runningPlan = false }
        do {
            let prior = fusionDrafts.dropLast().last
            let restored: [PrintMesh]
            if let prior { restored = try await readSnapshot(prior, in:folder) }
            else { restored = original }
            guard ready else { return }
            preview = restored
            fusionDrafts.removeLast()
            surface = nil; selected = preview.count == 1 ? 0 : nil
            issue = nil; savedURL = nil; revision = UUID()
            dirty = true
            try persist()
        } catch { issue = error.localizedDescription }
    }

    private func applyPocket(_ proposal: PocketProposal, fusion: Bool) async {
        guard let pocket, !locked, !editing, original.count == 1 else { return }
        attaching = true
        defer { attaching = false }
        do {
            let before = original[0]
            let local = try pocket.resized(before, width: proposal.width, depth: proposal.depth)
            var result = local
            if fusion {
                await prepareFusion()
                guard ready, hasFusion, let verified = try await FusionWorkshop.run(before, edit: local, indices: pocket.indices, endpoint: fusionEndpoint) else {
                    throw ShelfError.message(L("edit.fusionError"))
                }
                result = verified
            }
            guard ready else { return }
            issue = nil
            surface = nil
            preview = [result]
            manualWidth = proposal.width
            manualDepth = proposal.depth
            appliedPocket = proposal
            settings = baseline
            modeling = true
            savedURL = nil
            revision = UUID()
            changed()
        } catch { issue = L(fusion ? "edit.fusionError" : "edit.invalid") }
    }

    private func measurePocket() async {
        pocket = nil
        guard original.count == 1, let mesh = original.first, attachment?.hasGCode == false else { return }
        let found = await Task.detached { InsertPocket.detect(mesh) }.value
        guard found.count == 1, let candidate = found.first, candidate.width >= 0.5, candidate.height >= 0.4 else { return }
        pocket = candidate
        manualWidth = appliedPocket?.width ?? candidate.width
        manualDepth = appliedPocket?.depth ?? candidate.height
    }

    private func accept(_ file: URL) {
        if ["png","jpeg","jpg"].contains(file.pathExtension.lowercased()) { image = file; return }
        Task { await attachItem(nil, file: file) }
    }

    private func detachFile() {
        renderTask?.cancel()
        fusionDrafts = []; surface = nil
        attachment = nil; original = []; preview = []; selected = nil; target = nil
        editing = false; rendering = false; modeling = false; savedURL = nil
        appliedPocket = nil; pocket = nil; baseline = nil; settings = nil
        model.workshopDownload = nil
        pendingPage = nil
        revision = UUID()
        changed()
    }

    @discardableResult
    private func attachItem(_ libraryItem: ShelfItem?, file: URL? = nil) async -> Bool {
        guard !locked, ready else { return false }
        attaching = true
        defer { attaching = false }
        do {
            let item: ShelfItem
            if let libraryItem { item = libraryItem }
            else if let file { item = try await model.attachWorkshopFile(file) }
            else { return false }
            guard !item.isTrashed, !item.hasGCode else { throw ShelfError.message(L("chat.unavailable")) }
            let url = model.fileURL(item)
            let (parts, process) = try await Task.detached {
                (try PrintMesh.read(url), try? ProcessValues.read(url))
            }.value
            guard ready else { return false }
            detachFile()
            attachment = item
            original = parts; preview = parts; baseline = process; settings = process
            selected = parts.count == 1 ? 0 : nil
            await measurePocket()
            guard ready else { return false }
            if title.isEmpty { title = item.title }
            modeling = true; issue = nil
            if directory == nil {
                let existing = model.workshopRoot.appendingPathComponent(item.projectFolder).appendingPathComponent("Workshop")
                if FileManager.default.fileExists(atPath: existing.path) {
                    let distinct = ShelfItem(id: project.id.uuidString, title: title, filename: "", filePath: "")
                    directory = try LibraryViewModel.child("Workshop", under: model.projectDirectory(distinct))
                }
            }
            try persist()
            return true
        } catch { issue = error.localizedDescription; return false }
    }

    private func openDownload(_ page: URL) {
        do {
            try persist()
            model.workshopDownload = (page.absoluteString,project.id,Date())
            model.showMakerWorld(page)
        } catch { issue = error.localizedDescription }
    }

    private func resolveLink() async -> Bool {
        let links = WorkshopFiles.links(message)
        guard links.count == 1, let url = links.first else { issue = L("edit.single"); return false }
        let item: ShelfItem
        if MakerWorldBrowserPolicy.modelKey(url.absoluteString) != nil {
            guard let existing = WorkshopFiles.match(url, items: model.items) else {
                pendingPage = URL(string: WorkshopFiles.draftText(url.absoluteString))
                issue = L("edit.linkHint")
                return false
            }
            item = existing
        } else {
            attaching = true
            do {
                let handoff = try MakerWorldBrowserPolicy.handoff(remote: url, name: url.lastPathComponent, page: nil)
                let result = try await model.receiveNativeBrowserDownload(handoff)
                guard let imported = model.items.first(where: { $0.id == result.itemID }) else { throw MakerWorldLinkError.invalidLink }
                item = imported
                attaching = false
            } catch { attaching = false; issue = error.localizedDescription; return false }
        }
        guard ready else { return false }
        if item.id != attachment?.id {
            guard await attachItem(item) else { return false }
        }
        message = WorkshopFiles.withoutLinks(message).trimmingCharacters(in: .whitespacesAndNewlines)
        guard WorkshopFiles.links(message).isEmpty else { issue = L("edit.single"); return false }
        pendingPage = nil
        changed()
        return true
    }

    private func attach() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png] + ["3mf","stl","obj"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let file = panel.url { accept(file) }
    }

    private func send() async {
        guard canSend else { return }
        if !WorkshopFiles.links(message).isEmpty {
            guard await resolveLink() else { return }
            if message.isEmpty { return }
        }
        guard client.signedIn else { issue = L("workshop.login"); return }
        answering = true
        interrupted = false
        do {
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                title = String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
            }
            _ = try choice.arguments(in: client.models)
            try persist()
            issue = nil
            let copy = image
            let part = selectionText
            var active = editing && !preview.isEmpty ? draft : nil
            if draft.kind == .tray {
                active?.lid = draft.style
                active?.clearance = draft.gap
            }
            let meshes = preview, index = selected, point = surface
            let isImport = attachment != nil && (!editing || draft.kind == .resize)
            let geometry = isImport ? await Task.detached { GeometryBrief(meshes, selected:index, pick:point) }.value : nil
            guard ready else { return }
            let context = WorkshopPrompt.Context(
                title: String(title.prefix(180)), printerPreset: String(model.preferences.printerPreset.prefix(120)),
                processPreset: String(model.preferences.printerProcess.prefix(120)),
                materials: (attachment?.materials ?? []).prefix(12).map { String($0.prefix(64)) },
                parts: preview.count, selected: part, activeDraft: active, process: editing || !fusionDrafts.isEmpty || appliedPocket != nil ? nil : settings,
                imported: attachment != nil && (!editing || draft.kind == .resize),
                fileName: attachment?.readableName,
                partSummary: preview.prefix(24).map { String($0.name.prefix(70)) + " " + meshDimensions($0.bounds.max - $0.bounds.min) },
                pocketMM: editing || !fusionDrafts.isEmpty ? nil : pocket.map { [$0.width, $0.height] },
                currentPocket: editing || !fusionDrafts.isEmpty ? nil : appliedPocket, geometry: geometry)
            let question = String(message.prefix(5000))
            let relevant = turns.filter { $0.sourceID == nil || $0.sourceID == attachment?.id }
            let reply = try await client.ask(question, context: context, turns: relevant, image: copy, search: search, choice: choice, meshes: meshes)
            let turn = WorkshopTurn(question: question, reply: reply, image: copy?.lastPathComponent, selection: point?.label ?? part, sourceID: attachment?.id, meshKey: meshKey)
            guard ready else { return }
            turns.append(turn)
            message = ""; image = nil; answering = false
            dirty = true
            try persist()
        } catch {
            answering = false
            interrupted = true
            issue = error.localizedDescription
        }
    }

    private func save(open: Bool) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            issue = nil
            try persist()
            if savedURL == nil {
                let folder = try projectFolder()
                let versions = try LibraryViewModel.child("Versions", under: folder)
                let label = ShelfItem.cleanStem(title.isEmpty ? L("workshop.title") : title)
                var n = 1
                var output = versions.appendingPathComponent("\(label) v\(n).3mf")
                while FileManager.default.fileExists(atPath: output.path) {
                    n += 1
                    output = versions.appendingPathComponent("\(label) v\(n).3mf")
                }
                let file = output, parts = preview
                if !fusionDrafts.isEmpty {
                    try await Task.detached { try PrintMesh.write(parts, title: label, to: file) }.value
                } else if let source = attachment, !editing, appliedPocket != nil, let before = original.first, let after = parts.first {
                    let archive = model.fileURL(source)
                    try await Task.detached { try PrintMesh.copyEditedProject(archive, to: file, original: before, changed: after) }.value
                } else if let source = attachment, !editing, settings == baseline {
                    try FileManager.default.copyItem(at: model.fileURL(source), to: file)
                } else if let source = attachment, !editing, let settings {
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
        if let url = parts?.url { model.showMakerWorld(url) }
    }
}
