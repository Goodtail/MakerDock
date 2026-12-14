import Foundation
import PlateShelfCore
import simd

/// Fixed programs exchange typed mesh data through a temporary directory. No chat text or original paths.
enum FusionWorkshop {
    private final class LocalOnly: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    static func endpoint(_ configured: String?) -> URL {
        let fallback = URL(string: "http://127.0.0.1:27182/mcp")!
        guard let configured, let url = URL(string: configured), url.scheme == "http",
              ["127.0.0.1","localhost"].contains(url.host), url.user == nil, url.password == nil,
              let port = url.port, (1024...65535).contains(port), ["","/","/mcp"].contains(url.path) else { return fallback }
        return URL(string: "http://127.0.0.1:\(port)/mcp")!
    }

    // All callers use bundled, fixed programs. No assistant text is executable.
    static func execute(_ script: String?, endpoint: URL) async throws -> String {
        guard endpoint == self.endpoint(endpoint.absoluteString) else { throw ShelfError.message(L("edit.fusionError")) }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.connectionProxyDictionary = [:]
        let session = URLSession(configuration: config, delegate: LocalOnly(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var identifier: String?
        let error = ShelfError.message(L("edit.fusionError"))
        func rpc(_ method: String, _ params: [String:Any], _ id: Int?) async throws -> [String:Any] {
            var request = URLRequest(url: endpoint, timeoutInterval: method == "tools/call" ? 60 : 4)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            if let identifier { request.setValue(identifier, forHTTPHeaderField: "MCP-Session-Id") }
            var body: [String:Any] = ["method":method, "jsonrpc":"2.0", "params":params]
            if let id { body["id"] = id }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), data.count < 3_000_000 else { throw error }
            if method == "initialize" { identifier = http.value(forHTTPHeaderField: "MCP-Session-Id") }
            guard let id else { return [:] }
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String:Any],
                  object["id"] as? Int == id, let result = object["result"] as? [String:Any] else { throw error }
            return result
        }
        let hello = try await rpc("initialize", ["protocolVersion":"2025-06-18","capabilities":[String:String](),
            "clientInfo":["name":"MakerDock","version":Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.1.4"]], 1)
        guard let info = hello["serverInfo"] as? [String:Any], let name = info["name"] as? String,
              name == "MCP Server Adapter" || name.localizedCaseInsensitiveContains("Fusion") else { throw error }
        _ = try await rpc("notifications/initialized", [:], nil)
        let catalog = try await rpc("tools/list", [:], 2)
        guard let tools = catalog["tools"] as? [[String:Any]],
              tools.contains(where: { $0["name"] as? String == "fusion_mcp_execute" }) else { throw error }
        guard let script else { return "" }
        try Task.checkCancellation()
        let result = try await rpc("tools/call", ["name":"fusion_mcp_execute","arguments":["featureType":"script","object":["language":"python","script":script]] as [String:Any]],3)
        guard let content = result["content"] as? [[String:Any]], let text = content.first?["text"] as? String,
              let envelope = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String:Any] else { throw error }
        guard envelope["success"] as? Bool == true, let message = envelope["message"] as? String else {
            let detail = envelope["error"] as? String ?? ""
            if detail.contains("AttributeError") { throw error }
            throw ShelfError.message(L("cad.invalid"))
        }
        return message
    }

    static func run(_ mesh: PrintMesh? = nil, edit: PrintMesh? = nil, indices: [Int] = [], endpoint: URL) async throws -> PrintMesh? {
        let error = ShelfError.message(L("edit.fusionError"))
        if mesh == nil { _ = try await execute(nil, endpoint: endpoint) }
        guard let mesh else { return nil }
        guard mesh.vertices.count <= 60_000, mesh.indices.count <= 360_000,
              indices.allSatisfy({ mesh.vertices.indices.contains($0) && edit?.vertices.indices.contains($0) == true }) else { throw error }
        let replacement = indices.compactMap { edit?.vertices[$0] }
        func points(_ list: [SIMD3<Float>]) -> [[Float]] { list.map { [$0.x,$0.y,$0.z] } }
        let data = try JSONSerialization.data(withJSONObject: ["vertices":points(mesh.vertices), "triangles":mesh.indices,
            "indices":indices,"replacement":points(replacement)] as [String:Any])
        guard data.count < 4_000_000 else { throw error }
        let script = """
        import adsk.core, adsk.fusion, json
        def run(_context: str):
            data=json.loads('\(String(decoding: data, as: UTF8.self))')
            app=adsk.core.Application.get()
            doc=app.documents.add(adsk.core.DocumentTypes.FusionDesignDocumentType)
            design=adsk.fusion.Design.cast(doc.products.itemByProductType('DesignProductType'))
            design.designType=adsk.fusion.DesignTypes.DirectDesignType
            vertices=data['vertices']
            for i,xyz in zip(data['indices'],data['replacement']):
                vertices[i]=xyz
            body=design.rootComponent.meshBodies.addByTriangleMeshData([v/10 for xyz in vertices for v in xyz],data['triangles'],[],[])
            body.name='MakerDock'
            mesh=body.mesh
            nodes=mesh.nodeCoordinates
            app.activeViewport.fit()
            print(json.dumps({'count':mesh.triangleCount,'points':[[round(v*10,5) for v in nodes[i].asArray()] for i in data['indices']]}))
        """
        let message = try await execute(script, endpoint: endpoint)
        struct Report: Decodable { var count: Int; var points: [[Float]] }
        let report = try JSONDecoder().decode(Report.self, from: Data(message.utf8))
        guard report.count == mesh.indices.count/3, report.points.count == indices.count else { throw error }
        var edited = mesh
        for (n, xyz) in report.points.enumerated() {
            guard xyz.count == 3 else { throw error }
            let point = SIMD3(xyz[0],xyz[1],xyz[2])
            guard simd_distance(point,replacement[n]) < 0.002 else { throw error }
            edited.vertices[indices[n]] = point
        }
        return edited
    }
}
