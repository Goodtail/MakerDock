import Foundation
import PlateShelfCore

struct PocketProposal: Codable, Equatable {
    let width: Float
    let depth: Float
    var label: String { String(format: "Ø %.2f × %.2f mm", width, depth) }
    func valid(for size: [Float]?) -> Bool {
        guard let size, size.count == 2 else { return false }
        return width >= 0.5 && depth >= 0.4 && width <= size[0] && depth <= size[1]
    }
}

enum WorkshopFiles {
    static func read(_ file: URL) throws -> [PrintMesh] {
        let flags = try file.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard flags.isRegularFile == true, flags.isSymbolicLink == false,
              (flags.fileSize ?? Int.max) <= 500_000_000 else { throw CocoaError(.fileReadUnsupportedScheme) }
        switch file.pathExtension.lowercased() {
        case "3mf": return try PrintMesh.read(file)
        case "stl": return [try PrintMesh.stl(file)]
        case "obj":
            guard (flags.fileSize ?? Int.max) < 32_000_000 else { throw CocoaError(.fileReadTooLarge) }
            var vertices = [SIMD3<Float>](), indices = [UInt32]()
            for line in try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline) {
                let fields = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
                if fields.first == "v" {
                    guard fields.count >= 4, vertices.count < 500_000,
                          let x = Float(fields[1]), let y = Float(fields[2]), let z = Float(fields[3]),
                          [x,y,z].allSatisfy({ abs($0) < 100_000 }) else { throw CocoaError(.fileReadCorruptFile) }
                    vertices.append([x,y,z])
                } else if fields.first == "f" {
                    guard (4...5).contains(fields.count), indices.count < 1_500_000 else { throw CocoaError(.fileReadCorruptFile) }
                    let face = try fields.dropFirst().map { field -> UInt32 in
                        guard let n = Int(field.prefix { $0 != "/" }), n != 0 else { throw CocoaError(.fileReadCorruptFile) }
                        let i = n > 0 ? n-1 : vertices.count+n
                        guard vertices.indices.contains(i) else { throw CocoaError(.fileReadCorruptFile) }
                        return UInt32(i)
                    }
                    indices += [face[0],face[1],face[2]]
                    if face.count == 4 { indices += [face[0],face[2],face[3]] }
                }
            }
            guard !indices.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            return [PrintMesh(name: file.lastPathComponent, vertices: vertices, indices: indices)]
        default: throw CocoaError(.fileReadUnsupportedScheme)
        }
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func recognized(_ text: String) -> [NSTextCheckingResult] {
        guard text.contains("https://") else { return [] }
        return detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).filter { result in
            guard let url = result.url, url.scheme == "https" else { return false }
            if MakerWorldBrowserPolicy.modelKey(url.absoluteString) != nil { return true }
            guard url.pathExtension.lowercased() == "3mf",
                  (try? MakerWorldLinkPolicy.validateRemoteURL(url)) != nil else { return false }
            return true
        } ?? []
    }

    static func links(_ text: String) -> [URL] { recognized(text).compactMap(\.url) }

    static func withoutLinks(_ text: String, keepingPages: Bool = false) -> String {
        let result = NSMutableString(string: text)
        for match in recognized(text).reversed() {
            let raw = match.url?.absoluteString ?? ""
            let page = keepingPages ? ((try? MakerWorldLinkPolicy.canonicalPage(raw, includeProfile: true)) ??
                                      (try? MakerWorldLinkPolicy.canonicalPage(raw, includeProfile: false))) : nil
            result.replaceCharacters(in: match.range, with: page?.absoluteString ?? "")
        }
        return result as String
    }

    static func draftText(_ text: String) -> String { withoutLinks(text, keepingPages: true) }

    static func match(_ page: URL, items: [ShelfItem]) -> ShelfItem? {
        guard let key = MakerWorldBrowserPolicy.modelKey(page.absoluteString) else { return nil }
        let profile = MakerWorldBrowserPolicy.profileKey(page.absoluteString)
        let matches = items.filter { item in
            guard !item.isTrashed, !item.hasGCode, let source = item.makerWorldSource,
                  MakerWorldBrowserPolicy.modelKey(source.pageURL) == key else { return false }
            return profile == nil || MakerWorldBrowserPolicy.profileKey(source.profileURL ?? source.pageURL) == profile
        }
        return matches.count == 1 ? matches.first : nil
    }
}

extension LibraryViewModel {
    func attachWorkshopFile(_ file: URL) async throws -> ShelfItem {
        guard let repository else { throw ShelfError.message(L("library.unavailable")) }
        let name = ShelfItem.cleanStem(file.deletingPathExtension().lastPathComponent)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let input = try await Task.detached {
            let parts = try WorkshopFiles.read(file)
            if file.pathExtension.lowercased() == "3mf" { return file }
            let url = temp.appendingPathComponent(name + ".3mf")
            try PrintMesh.write(parts, title: name, to: url)
            return url
        }.value
        let result = try await repository.importFile(at: input, restoreTrashed: false)
        guard !result.item.isTrashed else { throw ShelfError.message(L("chat.unavailable")) }
        await reload()
        return result.item
    }
}
