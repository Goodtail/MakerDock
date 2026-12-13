import SwiftUI

struct WorkshopModel: Decodable, Identifiable {
    struct Effort: Decodable { let reasoningEffort: String }
    let model: String
    let displayName: String
    let defaultReasoningEffort: String
    let supportedReasoningEfforts: [Effort]
    let isDefault: Bool
    let hidden: Bool?
    var id: String { model }
    var efforts: [String] { supportedReasoningEfforts.map(\.reasoningEffort) }

    private struct Response: Decodable {
        struct Result: Decodable { let data: [WorkshopModel] }
        let id: Int
        let result: Result
    }

    static func decodeList(_ data: Data) -> [Self]? {
        for line in data.split(separator: 10) {
            if let message = try? JSONDecoder().decode(Response.self, from: Data(line)), message.id == 2 {
                return message.result.data.filter { $0.hidden != true && !$0.model.isEmpty && !$0.model.hasPrefix("-") }
            }
        }
        return nil
    }
}

struct WorkshopChoice: Equatable, Codable {
    var model: String?
    var effort: String?

    func resolved(in options: [WorkshopModel]) -> WorkshopModel? {
        if let model { return options.first { $0.id == model } }
        return options.first(where: \.isDefault)
    }

    func arguments(in options: [WorkshopModel]) throws -> [String] {
        if model == nil && effort == nil && resolved(in: options) == nil { return [] }
        guard let option = resolved(in: options) else { throw ShelfError.message(L("chat.pickAgain")) }
        var result = ["--model", option.model]
        if let effort = effort ?? (option.efforts.contains(option.defaultReasoningEffort) ? option.defaultReasoningEffort : nil) {
            guard option.efforts.contains(effort),
                  effort.range(of: "^[a-z0-9_-]+$", options: .regularExpression) != nil else {
                throw ShelfError.message(L("chat.pickAgain"))
            }
            result += ["-c", "model_reasoning_effort=\"\(effort)\""]
        }
        return result
    }
}

struct WorkshopModelPicker: View {
    @ObservedObject var client: WorkshopClient
    @Binding var choice: WorkshopChoice
    private var selected: WorkshopModel? { choice.resolved(in: client.models) }

    var body: some View {
        HStack(spacing: 14) {
            Menu {
                option(L("chat.default"), checked: choice.model == nil) { choice = WorkshopChoice() }
                Divider()
                ForEach(client.models) { model in
                    option(model.displayName, checked: choice.model == model.id) {
                        choice = WorkshopChoice(model: model.id)
                    }
                }
                Divider()
                Button(L("chat.reload")) { Task { await client.refreshModels() } }
            } label: {
                label(selected?.displayName ?? choice.model ?? L("chat.gpt"), symbol: "cpu")
            }.help(L("chat.gpt")).accessibilityLabel(L("chat.gpt"))
            Menu {
                option(L("chat.default"), checked: choice.effort == nil) { choice.effort = nil }
                ForEach(selected?.efforts ?? [], id: \.self) { effort in
                    option(effort.capitalized, checked: effort == choice.effort) {
                        choice.model = selected?.id
                        choice.effort = effort
                    }
                }
            } label: {
                label((choice.effort ?? selected?.defaultReasoningEffort)?.capitalized ?? L("chat.effort"), symbol: "speedometer")
            }.help(L("chat.effort")).accessibilityLabel(L("chat.effort")).disabled(selected?.efforts.isEmpty != false && choice.effort == nil)
            if client.loadingModels { ProgressView().controlSize(.small) }
        }.menuStyle(.borderlessButton).fixedSize()
    }

    private func option(_ title: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if checked { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private func label(_ text: String, symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(Design.secondary)
            Text(text).lineLimit(1).font(.system(size: 12, weight: .medium))
        }.frame(height: 26).contentShape(Rectangle())
    }
}
