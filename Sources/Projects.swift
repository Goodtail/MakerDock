import SwiftUI
import PlateShelfCore
import CryptoKit

extension ShelfItem {
    static func cleanStem(_ value: String) -> String {
        let safe = value.components(separatedBy: CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:◆\\"))).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return safe.isEmpty ? "Model" : String(safe.unicodeScalars.prefix(46))
    }

    var readableName: String {
        let stem = (filename as NSString).deletingPathExtension
        let opaque = stem.range(of: #"^(?:[a-fA-F0-9-]{20,}|[0-9]{8,}|MakerWorld 모델|download)$"#, options: .regularExpression) != nil
        if !opaque, filename.utf8.count < 240, filename.lowercased().hasSuffix(".3mf"),
           !filename.hasPrefix("."), !filename.contains("/"), !filename.contains(":") { return filename }
        let titleStem = title == stem ? (profileTitle ?? "Model") : title
        return Self.cleanStem(titleStem) + ".3mf"
    }

    var projectFolder: String {
        if let project = projectOrigin { return project }
        let author = designer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let identity = author.isEmpty ? (modelID ?? id) : author.lowercased()
        let name = Self.cleanStem(title)
        let digest = SHA256.hash(data: Data((title.lowercased() + "\n" + identity).utf8))
        return name + " ◆ " + digest.prefix(5).map { String(format: "%02x", $0) }.joined()
    }
}

struct ProjectRows {
    let rows: [ShelfItem]
    let versions: [String: [ShelfItem]]
    @ViewBuilder func badge(_ item: ShelfItem) -> some View {
        if let count = versions[item.id]?.count, count > 1 {
            Label("\(count)", systemImage: "square.stack").font(.caption.bold()).padding(.horizontal, 9)
                .padding(.vertical, 5).background(.regularMaterial, in: Capsule()).padding(8).allowsHitTesting(false)
        }
    }
}

extension LibraryViewModel {
    var projects: ProjectRows {
        let files = visibleItems
        guard groupVersions, !selectionMode, filter != .trash else { return ProjectRows(rows: files, versions: [:]) }
        var seen = Set<String>(), rows = [ShelfItem](), versions = [String: [ShelfItem]]()
        let legacy = rootURL.appendingPathComponent("WorkingCopies").path + "/"
        let roots = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.projectFolder) })
        let keys = Dictionary(uniqueKeysWithValues: files.map { item -> (String, String) in
            if item.projectOrigin == nil {
                for path in item.sourcePaths where path.hasPrefix(legacy) {
                    if let id = path.dropFirst(legacy.count).split(separator: "/").first,
                       let parent = roots[String(id)], id != item.id { return (item.id, parent) }
                }
            }
            return (item.id, roots[item.id] ?? item.projectFolder)
        })
        let groups = Dictionary(grouping: files) { keys[$0.id] ?? $0.id }
        for item in files {
            let key = keys[item.id] ?? item.id
            guard seen.insert(key).inserted, let group = groups[key] else { continue }
            let shown = group.first { $0.id == selectionID } ?? item
            rows.append(shown)
            versions[shown.id] = group.sorted { $0.importedAt > $1.importedAt }
        }
        return ProjectRows(rows: rows, versions: versions)
    }

    func chooseProjects() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("project.choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let root = url.resolvingSymlinksInPath()
        guard root.path != rootURL.path, !root.path.hasPrefix(rootURL.path + "/"), !rootURL.path.hasPrefix(root.path + "/") else {
            errorMessage = L("project.hint")
            return
        }
        preferences.projectsPath = root.path
        savePreferences()
    }

    func projectOrigin(_ url: URL) -> String? {
        let path = preferences.projectsPath
        let legacy = rootURL.appendingPathComponent("WorkingCopies").path + "/"
        if url.path.hasPrefix(legacy), let key = url.path.dropFirst(legacy.count).split(separator: "/").first {
            return items.first { $0.id == key }?.projectFolder
        }
        guard !path.isEmpty, url.path.hasPrefix(path + "/"),
              let folder = url.path.dropFirst(path.count + 1).split(separator: "/").first,
              folder.contains(" ◆ ") else { return nil }
        return String(folder)
    }

    func projectDirectory(_ item: ShelfItem) throws -> URL {
        let root = preferences.projectsPath.isEmpty ? rootURL.appendingPathComponent("Projects") : URL(fileURLWithPath: preferences.projectsPath)
        return try Self.child(item.projectFolder, under: root)
    }

    static func child(_ name: String, under root: URL) throws -> URL {
        let fm = FileManager.default
        guard !name.contains("/"), name != ".", name != "..", !name.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        let url = root.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw CocoaError(.fileWriteNoPermission) }
        return url
    }

    func projectCopy(_ item: ShelfItem, fresh: Bool) throws -> URL {
        let fm = FileManager.default
        let project = try projectDirectory(item)
        let base = try Self.child(item.importedAt.formatted(.iso8601).replacingOccurrences(of: ":", with: "-") + " · " + item.id.prefix(8), under: project)
        let existing = try fm.contentsOfDirectory(atPath: base.path).compactMap { Int($0) }.filter { $0 > 0 && $0 < Int.max }.max() ?? 0
        let folder = try Self.child(String(max(1, fresh ? existing + 1 : existing)), under: base)
        let url = folder.appendingPathComponent(item.readableName)
        if !fm.fileExists(atPath: url.path) {
            try fm.copyItem(at: fileURL(item), to: url)
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        }
        let flags = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard flags.isRegularFile == true, flags.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
        return url
    }
}

struct VersionList: View {
    @ObservedObject var model: LibraryViewModel
    let item: ShelfItem
    @State private var preview: ShelfItem?
    var body: some View {
        let versions = model.projects.versions[item.id] ?? [item]
        VStack(alignment: .leading, spacing: 6) {
            Button {
                do { NSWorkspace.shared.activateFileViewerSelecting([try model.workingCopy(for: item)]) }
                catch { model.errorMessage = error.localizedDescription }
            } label: { Label(item.readableName, systemImage: "folder").lineLimit(1).truncationMode(.middle) }
                .buttonStyle(.link).help(L("project.reveal"))
            if versions.count > 1 {
                DisclosureGroup(L("project.versions") + " (\(versions.count))") {
                    ForEach(Array(versions.enumerated()), id: \.element.id) { index, version in
                        HStack(spacing: 3) {
                        Button { model.selectionID = version.id } label: {
                            HStack {
                                Image(systemName: version.id == item.id ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(version.importedAt.formatted(date: .abbreviated, time: .standard)).bold()
                                    VersionChanges(url: model.fileURL(version), older: versions.indices.contains(index + 1) ? model.fileURL(versions[index + 1]) : nil)
                                    Text(version.readableName).lineLimit(1).truncationMode(.middle)
                                    Text(([version.materials.joined(separator: ", "), version.printerModel, version.profileTitle, version.note].compactMap { $0 }.filter { !$0.isEmpty } + ["\(version.plates.count)P"]).joined(separator: " · ")).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }.padding(6).background(version.id == item.id ? Design.selection : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                        Button { preview = version } label: { Image(systemName: "cube") }.buttonStyle(.borderless).help(L("mesh.preview"))
                        }
                    }
                }
            }
        }.font(.callout)
            .sheet(item: $preview) { ModelPreview(item: $0, model: model) }
    }
}

private struct VersionChanges: View {
    let url: URL
    let older: URL?
    @State private var details = ""
    var body: some View {
        Text(details).font(.caption).foregroundStyle(Design.accent).fixedSize(horizontal: false, vertical: true)
            .task(id: url) {
                let (info, prior) = await Task.detached(priority: .utility) { [url, older] in
                    (try? VersionSummary(at: url), older.flatMap { try? VersionSummary(at: $0) })
                }.value
                guard let info, !Task.isCancelled else { return }
                var fields = [ByteCountFormatter.string(fromByteCount: Int64(info.bytes), countStyle: .file)]
                if let prior {
                    if prior.model != info.model { fields.append(L("project.modelChange")) }
                    if prior.settings != info.settings { fields.append(L("project.settingsChange")) }
                }
                if let process = info.process {
                    fields += [String(format: "%.2f mm", process.layer), L("workshop.walls") + " \(process.walls)", "\(process.infill)%"]
                }
                details = fields.joined(separator: " · ")
            }
    }
}
