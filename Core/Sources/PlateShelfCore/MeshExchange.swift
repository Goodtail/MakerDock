import Foundation
import ZIPFoundation

extension PrintMesh {
    public static func write(_ parts: [Self], title: String, to url: URL) throws {
        guard !parts.isEmpty, parts.count <= 1024, parts.reduce(0, { $0 + $1.indices.count }) <= 4_500_000,
              !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteUnknown) }
        func escaped(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        var xml = #"<model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">"#
        xml += "<metadata name=\"Title\">\(escaped(title))</metadata><resources>"
        for (i, p) in parts.enumerated() {
            guard !p.indices.isEmpty, p.indices.count.isMultiple(of: 3),
                  p.indices.allSatisfy({ Int($0) < p.vertices.count }) else { throw CocoaError(.fileWriteUnknown) }
            xml += "<object id=\"\(i+1)\" name=\"\(escaped(p.name))\" type=\"model\"><mesh><vertices>"
            for v in p.vertices {
                guard v.x.isFinite, v.y.isFinite, v.z.isFinite else { throw CocoaError(.fileWriteUnknown) }
                xml += "<vertex x=\"\(v.x)\" y=\"\(v.y)\" z=\"\(v.z)\"/>"
            }
            xml += "</vertices><triangles>"
            for j in stride(from: 0, to: p.indices.count, by: 3) {
                xml += "<triangle v1=\"\(p.indices[j])\" v2=\"\(p.indices[j+1])\" v3=\"\(p.indices[j+2])\"/>"
            }
            xml += "</triangles></mesh></object>"
            guard xml.utf8.count < ArchiveLimits.modelXMLBytes else { throw LibraryError.limitExceeded("3MF") }
        }
        xml += "</resources><build>"
        for i in parts.indices { xml += "<item objectid=\"\(i+1)\"/>" }
        xml += "</build></model>"
        let files = [
            "[Content_Types].xml": #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/></Types>"#,
            "_rels/.rels": #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/></Relationships>"#,
            "3D/3dmodel.model": xml
        ]
        let temporary = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let archive = try Archive(url: temporary, accessMode: .create)
        for (path, text) in files.sorted(by: { $0.key < $1.key }) {
            let data = Data(text.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { offset, size in
                data.subdata(in: Int(offset)..<Int(offset)+size)
            }
        }
        try FileManager.default.moveItem(at: temporary, to: url)
    }

    public static func stl(_ url: URL) throws -> Self {
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) < 64_000_000 else { throw LibraryError.limitExceeded("STL") }
        let data = try Data(contentsOf: url)
        var vertices = [SIMD3<Float>](), indices = [UInt32](), ids = [SIMD3<Float>: UInt32]()
        func add(_ v: SIMD3<Float>) throws {
            guard max(abs(v.x),abs(v.y),abs(v.z)) < 100_000, v.x.isFinite, v.y.isFinite, v.z.isFinite, indices.count < 1_500_000 else { throw LibraryError.limitExceeded("STL") }
            if let id = ids[v] { indices.append(id) }
            else { let id = UInt32(vertices.count); vertices.append(v); ids[v] = id; indices.append(id) }
        }
        func word(_ offset: Int) -> UInt32 {
            data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        }
        if data.count >= 84, data.count == 84 + Int(word(80)) * 50 {
            for base in stride(from: 84, to: data.count, by: 50) {
                for i in [base+12, base+24, base+36] {
                    try add([Float(bitPattern: word(i)),Float(bitPattern: word(i+4)),Float(bitPattern: word(i+8))])
                }
            }
        } else if let text = String(data: data, encoding: .utf8), text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("solid") {
            for line in text.split(whereSeparator: \.isNewline) {
                let f = line.split(whereSeparator: \.isWhitespace)
                guard f.first == "vertex" else { continue }
                guard f.count == 4, let x = Float(f[1]), let y = Float(f[2]), let z = Float(f[3]) else { throw CocoaError(.fileReadCorruptFile) }
                try add([x,y,z])
            }
        }
        guard !indices.isEmpty, indices.count.isMultiple(of: 3) else { throw CocoaError(.fileReadCorruptFile) }
        return Self(name: url.deletingPathExtension().lastPathComponent, vertices: vertices, indices: indices)
    }
}
