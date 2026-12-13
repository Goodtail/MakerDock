import Foundation

/// Compare central directory checksums without expanding the mesh just to draw a list.
public struct VersionSummary: Sendable {
    public let model: [String: UInt32]
    public let settings: [String: UInt32]
    public let process: ProcessValues?
    public let bytes: Int
    public init(at url: URL) throws {
        let entries = try ThreeMFReader(url: url).entries
        model = entries.filter { $0.key.hasSuffix(".model") }.mapValues(\.checksum)
        settings = entries.filter { $0.key.hasSuffix(".config") }.mapValues(\.checksum)
        process = try? ProcessValues.read(url)
        bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    }
}
