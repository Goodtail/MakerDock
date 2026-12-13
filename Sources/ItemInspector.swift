import SwiftUI
import PlateShelfCore

struct ItemInspector: View {
    @ObservedObject var model: LibraryViewModel
    let item: ShelfItem
    @State private var preview = false
    @State private var zoomPlate: PlateRecord?
    @State private var tags = ""
    @State private var note = ""
    @State private var showRecord = false
    @State private var showSourceEditor = false
    @Binding var panel: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(L("detail.title")).font(.system(size: 14, weight: .semibold))
                Spacer()
                WorkspaceIcon(symbol: item.favorite ? "star.fill" : "star",
                              hint: item.favorite ? L("favorite.remove") : L("favorite.add")) { model.toggleFavorite(item) }
                Menu {
                    Button(L("finder.reveal")) { model.reveal(item) }
                    Button(L(model.fusionOpeningID == item.id ? "fusion.preparing" : "fusion.open")) { model.openInFusion(item) }
                        .disabled(model.fusionOpeningID != nil || model.isWorking)
                    Divider()
                    Button(role: .destructive) { Task { await model.trash(item) } } label: { Label(L("삭제"), systemImage: "trash") }
                        .disabled(model.isWorking)
                } label: { Image(systemName: "ellipsis").frame(width: 27, height: 28).contentShape(Rectangle()) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L("desk.more")).accessibilityLabel(L("desk.more"))
                WorkspaceIcon(symbol: "sidebar.right", hint: L("detail.close")) { model.selectionID = nil }
            }.padding(.horizontal, 18).padding(.vertical, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summary
                    actions
                    HStack(spacing: 0) {
                        ForEach(["desk.overview", "desk.files", "desk.records"], id: \.self) { key in
                            Button { panel = key } label: {
                                Text(L(key)).font(.system(size: 13, weight: panel == key ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.82)
                                    .foregroundStyle(panel == key ? Design.ink : Design.secondary)
                                    .frame(maxWidth: .infinity, minHeight: 36).contentShape(Rectangle())
                                    .overlay(alignment: .bottom) {
                                        if panel == key { Capsule().fill(Design.ink).frame(height: 2) }
                                    }
                            }.buttonStyle(.plain).accessibilityAddTraits(panel == key ? .isSelected : [])
                        }
                    }.background(alignment: .bottom) { Divider() }
                    switch panel {
                    case "desk.files": files
                    case "desk.records": records
                    default: overview
                    }
                }.padding(.horizontal, 18).padding(.bottom, 28)
            }
        }.background(Design.canvas)
        .sheet(isPresented: $preview) { ModelPreview(item: item, model: model) }
        .onAppear { tags = item.tags.joined(separator: ", "); note = item.note }
        .onDisappear {
            if tags != item.tags.joined(separator: ", ") || note != item.note { Task { await model.saveMetadata(item, tags: tags, note: note) } }
        }
        .sheet(isPresented: $showRecord) { PrintRecordSheet(model: model, item: item) }
        .sheet(isPresented: $showSourceEditor) { SourceLinkSheet(model: model, item: item) }
        .sheet(item: $zoomPlate) { plate in PlateZoomView(model: model, item: item, initialPlateID: plate.id) }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button { preview = true } label: {
                CoverArt(url: model.imageURL(item) ?? model.imageURL(item, plate: item.plates.first))
                    .frame(height: 172).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        Label(L("desk.shortpreview"), systemImage: "cube")
                            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 6)
                            .foregroundStyle(.white).background(.black.opacity(0.68), in: Capsule()).padding(10)
                    }
            }.buttonStyle(.plain).help(L("mesh.preview")).padding(.bottom, 6)
            Text(item.title).font(.system(size: 20, weight: .semibold)).tracking(-0.45)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            HStack {
                if let designer = item.designer, !designer.isEmpty { Text(designer).lineLimit(1).foregroundStyle(Design.secondary) }
                if model.isPrinted(item) { Image(systemName: "checkmark.seal.fill").foregroundStyle(Design.accent).help(L("출력 완료")) }
                Spacer(minLength: 0)
                if item.makerWorldSource != nil {
                    Button { model.openSource(item) } label: {
                        HStack(spacing: 3) { Text("MakerWorld"); Image(systemName: "arrow.up.right").font(.caption) }
                    }.buttonStyle(.plain).foregroundStyle(Design.accent)
                }
            }.font(Design.body)
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { model.openInStudio(item) } label: {
                    Label(L("studio.open"), systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity)
                }.buttonStyle(WorkspaceButton(kind: .primary, height: 38))
                Button { model.workshop = WorkshopProject(source: item) } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 20)
                }.buttonStyle(WorkspaceButton(kind: .outline, height: 38)).help(L("workshop.title")).accessibilityLabel(L("workshop.title"))
            }
            HStack(spacing: 8) {
                Button {
                    if model.isQueued(item) { model.filter = .queue }
                    else { Task { await model.enqueue([item]) } }
                } label: {
                    Label(model.isQueued(item) ? L("queue.show") : L("desk.queue"), systemImage: "list.bullet").frame(maxWidth: .infinity)
                }
                Button { showRecord = true } label: {
                    Label(L("desk.done"), systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                }
            }.buttonStyle(WorkspaceButton(kind: .outline, height: 34, inset: 4)).disabled(model.isWorking)
        }
    }

    private func metric(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L(key)).font(Design.caption).foregroundStyle(Design.secondary)
            Text(value).font(Design.value).lineLimit(2).help(value)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var overview: some View {
        HStack(alignment: .top, spacing: 10) {
            metric("desk.time", model.displayedEstimate(item).map { timeText($0.seconds) } ?? "—")
            metric("desk.material", item.materials.isEmpty ? "—" : item.materials.joined(separator: ", "))
            metric("desk.weight", weightText(item.weightGrams))
        }
        VStack(alignment: .leading, spacing: Design.medium) {
            HStack { Text(L("plates.title")).font(Design.heading); Spacer(); Text(String(format: L("plates.overviewCount"), item.plates.count)).font(Design.caption).foregroundStyle(Design.secondary) }
            if item.plates.isEmpty { Text(L("plates.empty")).font(Design.caption).foregroundStyle(Design.secondary) }
            ForEach(Array(item.plates.enumerated()), id: \.element.id) { index, plate in
                Button { zoomPlate = plate } label: {
                    HStack(spacing: Design.medium) {
                        ModelImage(url: model.imageURL(item, plate: plate), plateStage: true).frame(width: 64, height: 64)
                        VStack(alignment: .leading, spacing: Design.tiny) {
                            Text(plateTitle(plate)).font(Design.value).lineLimit(2)
                            if let estimate = model.displayedEstimate(item, plate: plate) { EstimateLabel(estimate: estimate) }
                            if item.preferredEstimate(for: plate) != nil,
                               let seconds = model.savedEstimate(item)?.plates.first(where: { $0.id == plate.id })?.estimatedSeconds {
                                Text(String(format: L("내 프린터 · %@"), String(timeText(seconds)))).font(Design.caption).foregroundStyle(Design.accent)
                            }
                            if let grams = plate.weightGrams { Text(weightText(grams)).font(Design.caption).foregroundStyle(Design.secondary) }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(Design.caption).foregroundStyle(Design.secondary)
                    }.padding(Design.small).background(Design.sidebarSurface, in: RoundedRectangle(cornerRadius: Design.imageRadius))
                }.buttonStyle(.plain).help(L("plate.zoom"))
                    .accessibilityLabel("\(index + 1). \(plateTitle(plate)), \(timeText(model.displayedEstimate(item, plate: plate)?.seconds)), \(L("plate.zoom"))")
            }
        }
        printerEstimateSection
        sourceSection
    }

    @ViewBuilder private var files: some View {
        CategoryMenu(model: model, item: item)
        VersionList(model: model, item: item)
        if let profile = item.profileTitle, !profile.isEmpty { Text(profile).font(Design.body).foregroundStyle(Design.secondary) }
        Button { model.reveal(item) } label: { Label(L("finder.reveal"), systemImage: "folder") }
            .buttonStyle(WorkspaceButton(kind: .outline))
        Text(item.readableName).font(Design.caption).foregroundStyle(Design.secondary).textSelection(.enabled)
        if model.copyCount(item) > 1 { Text(String(format: L("source.copies"), model.copyCount(item))).font(Design.caption).foregroundStyle(Design.secondary) }
        Button { model.openInFusion(item) } label: { Label(L(model.fusionOpeningID == item.id ? "fusion.preparing" : "fusion.open"), systemImage: "cube.transparent") }
            .buttonStyle(WorkspaceButton(kind: .outline)).disabled(model.fusionOpeningID != nil || model.isWorking).help(L("fusion.hint"))
        if let estimate = model.displayedEstimate(item) { EstimateLabel(estimate: estimate) }
        VStack(spacing: Design.medium) {
            if item.preferredEstimate?.source == .makerWorld, let fileTime = item.estimatedSeconds {
                info(L("3MF에 저장된 시간"), value: timeText(fileTime))
            }
            info(L("weight.estimated"), value: weightText(item.weightGrams))
            info(L("material"), value: item.materials.isEmpty ? "—" : item.materials.joined(separator: ", "))
            if let printer = item.printerModel, !printer.isEmpty { info(L("printer.profile"), value: printer) }
            info(L("file.kind"), value: item.hasGCode ? L("file.sliced") : L("file.project"))
        }
        if model.displayedEstimate(item) == nil {
            Text(L("estimate.explanation")).font(Design.caption).foregroundStyle(Design.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var records: some View {
        VStack(alignment: .leading, spacing: Design.medium) {
            Text(L("tags")).font(Design.heading)
            TextField(L("tags.placeholder"), text: $tags).textFieldStyle(.roundedBorder)
            Text(L("note")).font(Design.heading)
            TextEditor(text: $note).font(Design.body).frame(minHeight: Design.hero + Design.xlarge)
                .overlay(RoundedRectangle(cornerRadius: Design.controlRadius).stroke(Design.divider))
            HStack { Spacer(); Button(L("save")) { Task { await model.saveMetadata(item, tags: tags, note: note) } }.disabled(tags == item.tags.joined(separator: ", ") && note == item.note) }
        }
        Divider()
        VStack(alignment: .leading, spacing: Design.medium) {
            HStack { Text(L("history")).font(Design.heading); Spacer(); Button { showRecord = true } label: { Image(systemName: "plus") }.help(L("history.add")) }
            if item.printRuns.isEmpty { Text(L("history.empty")).font(Design.caption).foregroundStyle(Design.secondary) }
            ForEach(item.printRuns.sorted { $0.date > $1.date }) { run in
                VStack(alignment: .leading, spacing: Design.tiny) {
                    HStack { Image(systemName: run.status == "completed" ? "checkmark.circle" : "clock"); Text(runTitle(run.status)).font(Design.value); Spacer() }
                    Text(dateText(run.date)).font(Design.caption).foregroundStyle(Design.secondary)
                    if let start = run.startedAt, let end = run.completedAt {
                        Text(String(format: L("record.timeRange"), dateText(start), dateText(end))).font(Design.caption).foregroundStyle(Design.secondary)
                    }
                    if let seconds = run.durationSeconds { Label(timeText(seconds), systemImage: "clock").font(Design.value) }
                    ForEach(run.filaments ?? []) { filament in
                        Text([filament.name, filament.material, filament.grams.map { weightText($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Design.caption).foregroundStyle(Design.secondary)
                    }
                    Text(run.source == "manual" ? L("history.manual") : L("history.studio")).font(Design.caption).foregroundStyle(Design.secondary)
                    if !run.note.isEmpty { Text(run.note).font(Design.caption).lineLimit(3) }
                    if let path = run.movedTo {
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: {
                            Label(L("이동한 파일 보기"), systemImage: "folder")
                        }.buttonStyle(.link).font(Design.caption).help(path)
                    }
                }.padding(.vertical, Design.tiny)
            }
            Text(L("history.distinction")).font(Design.caption).foregroundStyle(Design.secondary)
        }
    }

    private var printerEstimateSection: some View {
        VStack(alignment: .leading, spacing: Design.small) {
            HStack(alignment: .firstTextBaseline) {
                Label(L("내 프린터"), systemImage: "printer").font(Design.value)
                Spacer()
                if model.calculatingItemID == item.id {
                    ProgressView().controlSize(.small)
                    Button(L("취소")) { model.estimateTask?.cancel() }.font(Design.caption)
                } else {
                    Button(model.savedEstimate(item) == nil ? L("시간 계산") : L("다시 계산")) { model.calculateEstimate(item) }
                        .disabled(model.pendingEstimateIDs.contains(item.id) || item.plates.isEmpty).font(Design.caption)
                }
            }
            if let error = model.estimateErrors[item.id] {
                Text(error).font(Design.caption).foregroundStyle(Design.warning).fixedSize(horizontal: false, vertical: true)
            }
            if let configuration = model.estimateConfiguration {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: Design.tiny) {
                        Text(configuration.machine).font(Design.caption)
                        Text(configuration.process.isEmpty ? L("파일의 출력 품질 · 재료 유지") : String(format: L("%@ · 파일 재료 유지"), String(configuration.process)))
                            .font(Design.caption).foregroundStyle(Design.secondary)
                    }
                    Spacer(minLength: Design.small)
                    if let record = model.savedEstimate(item) {
                        Text(timeText(record.total)).font(Design.value).foregroundStyle(Design.accent).monospacedDigit()
                            .help("\(record.calculatedAt.formatted()) · Studio \(record.studioVersion)")
                    }
                }
                HStack {
                    Text(model.calculatingItemID == item.id ? L("Studio에서 계산 중…") : L("출력 전에 Studio에서 최종 설정을 확인해 주세요."))
                        .font(Design.caption).foregroundStyle(Design.secondary)
                    Spacer(minLength: 0)
                    Button(L("설정")) { model.openSettings(.printer) }.buttonStyle(.link).font(Design.caption)
                }
            } else {
                Button(L("내 프린터 선택…")) { model.openSettings(.printer) }.buttonStyle(.link).font(Design.caption)
            }
        }.padding(Design.medium).background(Design.sidebarSurface, in: RoundedRectangle(cornerRadius: Design.controlRadius))
    }
    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: Design.small) {
            HStack { Text(L("source.title")).font(Design.heading); Spacer(); Button { showSourceEditor = true } label: { Image(systemName: "link.badge.plus") }.buttonStyle(.borderless).help(L("source.edit")) }
            if let source = item.makerWorldSource {
                Button { model.openSource(item) } label: {
                    HStack {
                        Image(systemName: "globe")
                        Text(L("browser.viewModel")).font(Design.value)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                    }.frame(maxWidth: .infinity).padding(.vertical, 5)
                }.buttonStyle(.bordered).tint(Design.accent).controlSize(.large)
                if let profile = source.profileURL, let url = URL(string: profile) {
                    Button { model.showMakerWorld(url) } label: { Label(L("출력 프로필"), systemImage: "square.stack") }
                        .buttonStyle(.bordered)
                }
                if let title = source.profileTitle, !title.isEmpty { Text(title).font(Design.caption).foregroundStyle(Design.secondary).lineLimit(2) }
                if source.estimatedSeconds != nil || source.plates?.isEmpty == false {
                    DisclosureGroup(L("보관한 웹 정보")) {
                        VStack(alignment: .leading, spacing: Design.small) {
                            if let count = source.plateCount { Text(String(format: L("출력 프로필 · %@ 플레이트"), String(count))) }
                            if let plates = source.plates {
                                ForEach(plates) { p in
                                    HStack { Text(p.name ?? String(format: L("plate.number"), p.id)); Spacer(); Text(timeText(p.estimatedSeconds)) }
                                    if let kind = p.plateType, !kind.isEmpty { Text(kind) }
                                }
                            }
                            Text(String(format: L("source.savedAt"), dateText(source.capturedAt)))
                            Text(L("source.webExplanation"))
                        }.padding(.top, Design.small)
                    }.font(Design.caption).foregroundStyle(Design.secondary)
                }
            } else {
                Text(L("source.missing")).font(Design.caption).foregroundStyle(Design.secondary)
                VStack(alignment: .leading, spacing: 6) {
                    Button { model.openSource(item) } label: { Label(L("browser.findModel"), systemImage: "magnifyingglass") }.buttonStyle(.bordered)
                    Button(L("source.edit")) { showSourceEditor = true }.buttonStyle(.bordered)
                }
            }
        }
    }
    private func info(_ label: String, value: String) -> some View {
        HStack(alignment: .top) { Text(label).foregroundStyle(Design.secondary); Spacer(); Text(value).font(Design.value).multilineTextAlignment(.trailing) }
    }
}
func runTitle(_ status: String) -> String {
    switch status {
    case "completed": return L("run.completed")
    case "failed": return L("run.failed")
    case "submitted": return L("run.submitted")
    case "prepared": return L("run.prepared")
    case "submission_failed": return L("run.submissionFailed")
    case "canceled": return L("run.canceled")
    case "interrupted": return L("run.interrupted")
    default: return L("run.record")
    }
}
struct PrintRecordSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: LibraryViewModel
    let item: ShelfItem
    @State private var details = PrintDetailsDraft()
    @State private var status = "completed"
    @State private var note = ""
    @State private var isSaving = false
    @State private var moveFiles = true
    @State private var sourcePath = ""
    @State private var directory: URL?
    private var sources: [URL] { model.printSources(item) }
    private var source: URL? { sourcePath.isEmpty ? nil : URL(fileURLWithPath: sourcePath) }
    var body: some View {
        VStack(alignment: .leading, spacing: Design.large) {
            Text(L("출력 결과 기록")).font(Design.detailTitle)
            ScrollView { VStack(alignment: .leading, spacing: Design.regular) {
            Text(item.title).foregroundStyle(Design.secondary).lineLimit(2)
            Picker(L("history.result"), selection: $status) { Text(L("run.completed")).tag("completed"); Text(L("run.failed")).tag("failed") }.pickerStyle(.segmented)
            PrintDetailsFields(draft: $details)
            Text(L("출력 메모")).font(Design.value)
            TextEditor(text: $note).font(Design.body).frame(height: 76)
                .overlay(RoundedRectangle(cornerRadius: Design.controlRadius).stroke(Design.divider))
                .accessibilityLabel(L("출력 메모"))
            if status == "completed" {
                Toggle(L("완료 폴더로 파일 이동"), isOn: $moveFiles)
                if moveFiles {
                    VStack(alignment: .leading, spacing: Design.small) {
                        if !sources.isEmpty {
                            Picker(L("이동할 파일"), selection: $sourcePath) {
                                Text(L("앱 보관 파일만 이동")).tag("")
                                ForEach(sources, id: \.path) { source in Text(source.path).tag(source.path) }
                            }.onChange(of: sourcePath) { _ in directory = model.printDestination(for: source) }
                            if sources.count > 1 { Text(L("선택한 원본 1개를 이동합니다. 다른 위치의 복제본은 유지됩니다.")).font(Design.caption).foregroundStyle(Design.secondary) }
                        }
                        HStack {
                            Label(L("이동 위치"), systemImage: "folder").font(Design.value)
                            Spacer()
                            if source != nil {
                                Button(L("폴더 변경…")) { if let chosen = model.selectCompletedFolder() { directory = chosen } }
                            }
                        }
                        Text((directory ?? model.printDestination(for: source)).path).font(Design.caption).foregroundStyle(Design.secondary)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Text(source == nil ? L("보관된 3MF를 앱의 출력 완료 폴더로 옮깁니다.") : L("원본과 앱 보관 파일을 정리합니다. 같은 이름이 있으면 번호를 붙여 보존합니다."))
                            .font(Design.caption).foregroundStyle(Design.secondary)
                    }.padding(Design.medium).background(Design.canvas, in: RoundedRectangle(cornerRadius: Design.controlRadius))
                }
            }
            Text(L("history.manualExplanation")).font(Design.caption).foregroundStyle(Design.secondary)
            }}
            if let error = model.errorMessage { Text(error).font(Design.caption).foregroundStyle(Design.warning) }
            HStack {
                if isSaving { ProgressView().controlSize(.small) }
                Spacer()
                Button(L("cancel")) { dismiss() }.keyboardShortcut(.cancelAction).disabled(isSaving)
                Button(status == "completed" && moveFiles ? L("완료 표시하고 이동") : L("기록 저장")) {
                    isSaving = true
                    Task {
                        if await model.recordPrint(item, status: status, note: note, moveFiles: moveFiles,
                                                   sourceURL: source, directoryURL: directory ?? model.printDestination(for: source),
                                                   durationSeconds: details.seconds, durationSource: details.durationSource, filaments: details.records, startedAt: details.startedAt, completedAt: details.completedAt) { dismiss() }
                        isSaving = false
                    }
                }.buttonStyle(.borderedProminent).tint(Design.action).foregroundStyle(Color.white).keyboardShortcut(.defaultAction).disabled(isSaving || model.isWorking || !details.valid)
            }
        }.padding(Design.xlarge).frame(width: 600, height: 740)
            .onAppear {
                details = model.printDetails(item)
                if model.printerMonitor.completionSession(itemID: item.id)?.terminalState == .failed { status = "failed" }
                sourcePath = model.preferences.completedMoveMode == "library" ? "" : sources.first?.path ?? ""
                directory = source == nil ? model.rootURL.appendingPathComponent("Files/Printed") : model.printDestination(for: source)
            }
    }
}
