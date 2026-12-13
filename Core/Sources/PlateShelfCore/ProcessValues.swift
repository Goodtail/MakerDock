import Foundation
import ZIPFoundation

/// Global process settings only. Never reuse an existing slice after an edit.
public struct ProcessValues: Codable, Equatable, Sendable {
    public var layer: Double
    public var walls: Int
    public var infill: Int
    public var valid: Bool {
        (0.04...0.8).contains(layer) && (1...20).contains(walls) && (0...100).contains(infill)
    }
    private static let path = "Metadata/project_settings.config"
    private static func settings(_ url: URL) throws -> [String: Any] {
        let archive = try ThreeMFReader(url: url)
        guard !archive.entries.keys.contains(where: { $0.hasSuffix(".gcode") || $0 == "metadata/slice_info.config" }),
              let data = try archive.read(path, limit: ArchiveLimits.settingsBytes),
              let values = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LibraryError.invalidSettings }
        return values
    }
    public static func read(_ url: URL) throws -> Self {
        let values = try settings(url)
        guard let height = values["layer_height"] as? String, let layer = Double(height),
              let count = values["wall_loops"] as? String, let walls = Int(count),
              let density = values["sparse_infill_density"] as? String, density.hasSuffix("%"),
              let infill = Int(density.dropLast()) else { throw LibraryError.invalidSettings }
        let result = Self(layer: layer, walls: walls, infill: infill)
        guard result.valid else { throw LibraryError.invalidSettings }
        return result
    }
    public func copy(_ source: URL, to target: URL) throws {
        guard valid, source != target else { throw LibraryError.invalidSettings }
        var values = try Self.settings(source)
        values["layer_height"] = String(layer)
        values["wall_loops"] = String(walls)
        values["sparse_infill_density"] = "\(infill)%"
        let output = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
        let fm = FileManager.default
        let temp = target.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        try fm.copyItem(at: source, to: temp)
        defer { try? fm.removeItem(at: temp) }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        do {
            let zip = try Archive(url: temp, accessMode: .update)
            guard let old = zip[Self.path] else { throw LibraryError.invalidSettings }
            try zip.remove(old)
            try zip.addEntry(with: Self.path, type: .file, uncompressedSize: Int64(output.count), compressionMethod: .deflate) { offset, count in
                output.subdata(in: Int(offset)..<Int(offset)+count)
            }
        }
        guard try Self.read(temp) == self else { throw LibraryError.invalidSettings }
        try fm.moveItem(at: temp, to: target)
    }
}
