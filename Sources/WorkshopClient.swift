import Foundation
import PlateShelfCore

struct WorkshopTurn: Codable, Identifiable {
    var id = UUID()
    var question: String
    var reply: WorkshopReply
    var image: String?
    var selection: String?
    var sourceID: String?
    var meshKey: String?
}

@MainActor final class WorkshopClient: ObservableObject {
    @Published var busy = false
    @Published var signedIn = false
    @Published var error: String?
    @Published var models: [WorkshopModel] = []
    @Published var loadingModels = false
    @Published var modelListFailed = false
    private static var cached: [WorkshopModel] = []
    private var process: Process?
    private var cancelled = false

    private func executable() throws -> String {
        let fm = FileManager.default
        let paths = [fm.homeDirectoryForCurrentUser.path + "/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "/Applications/Codex.app/Contents/Resources/codex"]
        guard let path = paths.first(where: { fm.isExecutableFile(atPath: $0) }) else { throw ShelfError.message(L("workshop.install")) }
        return path
    }

    private func environment() -> [String: String] {
        var values = ProcessInfo.processInfo.environment
        values["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + FileManager.default.homeDirectoryForCurrentUser.path + "/.local/bin"
        for key in ["OPENAI_API_KEY","CODEX_API_KEY","OPENAI_BASE_URL"] { values.removeValue(forKey: key) }
        return values
    }

    private func run(_ args: [String], input: String = "", timeout: Double = 150) async throws -> String {
        let fm = FileManager.default
        let path = try executable()
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temp) }
        let request = temp.appendingPathComponent("request")
        let response = temp.appendingPathComponent("response")
        try Data(input.utf8).write(to: request)
        guard fm.createFile(atPath: response.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let stdout = try FileHandle(forWritingTo: response), stdin = try FileHandle(forReadingFrom: request)
        defer { try? stdout.close(); try? stdin.close() }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        let exec = args.contains("exec")
        let lastMessage = temp.appendingPathComponent("answer")
        task.arguments = exec ? Array(args.dropLast()) + ["--output-last-message", lastMessage.path, "-"] : args
        task.currentDirectoryURL = temp
        task.environment = environment()
        task.standardInput = stdin
        task.standardOutput = exec ? FileHandle.nullDevice : stdout
        task.standardError = args == ["login","status"] ? stdout : FileHandle.nullDevice
        cancelled = false
        process = task
        defer { process = nil }
        try task.run()
        let limit = Date().addingTimeInterval(timeout)
        while task.isRunning {
            if Date() > limit || Task.isCancelled || cancelled {
                task.terminate()
                throw CancellationError()
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        if cancelled { throw CancellationError() }
        guard task.terminationStatus == 0 else { throw ShelfError.message(L("workshop.retry")) }
        return try String(contentsOf: exec ? lastMessage : response, encoding: .utf8)
    }

    func cancel() { cancelled = true; if process?.isRunning == true { process?.terminate() } }

    func check(login: Bool = false) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        do {
            if login { _ = try await run(["login"], timeout: 300) }
            let status = try await run(["login", "status"], timeout: 12)
            signedIn = status.localizedCaseInsensitiveContains("ChatGPT")
        } catch { signedIn = false; self.error = error.localizedDescription }
    }

    // Query Codex's local catalog only. No prompt, model file, or chat text is sent here.
    func refreshModels() async {
        guard !loadingModels else { return }
        loadingModels = true
        modelListFailed = false
        defer { loadingModels = false }
        do {
            let service = Process()
            service.executableURL = URL(fileURLWithPath: try executable())
            service.arguments = ["app-server", "--listen", "stdio://"]
            service.environment = environment()
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: root) }
            let file = root.appendingPathComponent("models")
            try Data().write(to: file)
            let output = try FileHandle(forWritingTo: file)
            let input = Pipe()
            defer {
                try? input.fileHandleForWriting.close()
                if service.isRunning { service.terminate() }
                try? output.close()
            }
            service.currentDirectoryURL = root
            service.standardInput = input
            service.standardOutput = output
            service.standardError = FileHandle.nullDevice
            try service.run()
            func send(_ json: String) throws {
                try input.fileHandleForWriting.write(contentsOf: Data((json + "\n").utf8))
            }
            try send(#"{"method":"initialize","id":1,"params":{"clientInfo":{"name":"makerdock","title":"MakerDock","version":"0.1.2"}}}"#)
            var initialized = false
            for _ in 0..<100 {
                try await Task.sleep(nanoseconds: 100_000_000)
                guard service.isRunning, output.offsetInFile < 4_000_000 else { break }
                let data = try Data(contentsOf: file)
                if !initialized {
                    let ready = data.split(separator: 10).contains { line in
                        let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
                        return object?["id"] as? Int == 1 && object?["result"] != nil
                    }
                    if ready {
                        try send(#"{"method":"initialized"}"#)
                        try send(#"{"method":"model/list","id":2,"params":{"limit":100}}"#)
                        initialized = true
                    }
                } else if let list = WorkshopModel.decodeList(data), !list.isEmpty {
                    models = list
                    Self.cached = list
                    return
                }
            }
            modelListFailed = true
        } catch is CancellationError { return }
        catch { modelListFailed = true }
    }

    static func fusionEndpoint() async -> URL {
        let fm = FileManager.default
        let paths = [fm.homeDirectoryForCurrentUser.path + "/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "/Applications/Codex.app/Contents/Resources/codex"]
        guard let path = paths.first(where: { fm.isExecutableFile(atPath: $0) }) else { return FusionWorkshop.endpoint(nil) }
        return await Task.detached {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: path)
            task.arguments = ["mcp","get","fusion","--json"]
            task.currentDirectoryURL = fm.homeDirectoryForCurrentUser
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            guard (try? task.run()) != nil else { return FusionWorkshop.endpoint(nil) }
            for _ in 0..<35 where task.isRunning { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard !task.isRunning else { task.terminate(); return FusionWorkshop.endpoint(nil) }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let info = try? JSONSerialization.jsonObject(with: data) as? [String:Any]
            let config = info?["transport"] as? [String:Any]
            return FusionWorkshop.endpoint(config?["url"] as? String)
        }.value
    }

    func loadModels() async {
        if !Self.cached.isEmpty { models = Self.cached }
        else { await refreshModels() }
    }

    func ask(_ message: String, context: WorkshopPrompt.Context, turns: [WorkshopTurn], image: URL?, search: Bool, choice: WorkshopChoice, meshes: [PrintMesh] = []) async throws -> WorkshopReply {
        guard !busy, signedIn else { throw ShelfError.message(L("workshop.login")) }
        busy = true
        defer { busy = false }
        var args = search ? ["--search"] : ["-c", "web_search=\"disabled\""]
        args += ["exec","--ignore-user-config","--ephemeral","--skip-git-repo-check","--sandbox","read-only","--disable","shell_tool","--color","never"]
        args += ["-c", try WorkshopPrompt.configuration()]
        args += try choice.arguments(in: models)
        if let image { args += ["--image", image.path] }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:folder) }
        var project = context
        if let geometry = project.geometry {
            let views = WorkshopViews.images(meshes,selected:geometry.focus.map { $0-1 },surface:geometry.pick)
            if !views.isEmpty {
                try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                for (index,bytes) in views.enumerated() {
                    let file = folder.appendingPathComponent("view-\(index).png")
                    try bytes.write(to:file,options:.atomic)
                    args += ["--image",file.path]
                }
                project.modelViews = views.count
            }
        }
        args.append("-")
        var retry = false
        while true {
            try Task.checkCancellation()
            var prompt = try WorkshopPrompt.input(message, context: project, turns: turns, search: search)
            if retry { prompt += "\nReturn a corrected JSON reply using the exact Fusion contract. Do not replace an imported part." }
            let result = try await run(args, input: prompt)
            var reply: WorkshopReply
            do { reply = try WorkshopReply.parse(result, context: project) }
            catch {
                guard project.geometry != nil, !retry else { throw error }
                retry = true
                continue
            }
            if let requests = reply.inspect {
                let sections = try await Task.detached {
                    try requests.map { try GeometryBrief.section($0,in:meshes) }
                }.value
                guard !cancelled else { throw CancellationError() }
                project.geometry?.sections += sections
                project.remainingInspections -= 1
                continue
            }
            if !search { reply.candidates = [] }
            return reply
        }
    }
}
