import Foundation
import Observation

/// What answers questions in Ask. It follows the settings for notes until the user picks another one there.
struct AskModel: Codable, Hashable {
    var place: Place
    var service: Service?
    var name = ""

    static func provider(_ service: Service, _ name: String) -> AskModel { AskModel(place: .api, service: service, name: name) }
    /// What the settings say.
    static var standard: AskModel {
        guard Place.writing == .api else { return AskModel(place: Place.writing) }
        return Account.active(.writing).map { .provider($0.service, $0.textModel) } ?? AskModel(place: .api)
    }

    /// The account with this model instead of the one from the settings.
    var account: Account? {
        guard place == .api, let service, var account = Account.saved(service) else { return nil }
        if !name.isEmpty { account.textModel = name }
        return account
    }

    @MainActor var canAnswer: Bool {
        switch place {
        case .api: return account.map { $0.isUsable && !$0.textModel.isEmpty } ?? false
        case .mac:
            #if os(iOS)
            return MacLink.shared.paired != nil || Assistant.isAvailable
            #else
            return Assistant.isAvailable
            #endif
        case .device: return Assistant.isAvailable
        }
    }
}

/// A model as its provider lists it.
struct OfferedModel: Codable, Hashable, Identifiable {
    let id: String
    /// The name for people, if the provider gives one.
    var title: String?

    private static let otherWork: Set<String> = ["embed", "embedding", "embeddings", "whisper", "tts", "audio", "realtime", "transcribe", "speech", "image", "imagen", "moderation", "sora", "veo", "video",
                                                 "rerank", "ocr", "guard", "safeguard", "lyria", "robotics", "aqa", "live", "orpheus", "dall"]
    /// OpenAI lists these too, but doesn't let them chat the usual way.
    private static let notChatting: Set<String> = ["pro", "codex", "instruct", "babbage", "davinci", "research", "computer"]

    /// Only the models with every word that was typed.
    static func matching(_ text: String, in list: [OfferedModel]) -> [OfferedModel] {
        let words = text.lowercased().split(separator: " ")
        return list.filter { model in words.allSatisfy { "\(model.title ?? "") \(model.id)".lowercased().contains($0) } }
    }

    /// Leaves out what can't write answers, and dated copies of a model that is in the list anyway.
    static func writers(_ list: [OfferedModel], from service: Service) -> [OfferedModel] {
        let ids = Set(list.map(\.id))
        var seen = Set<String>()
        return list.filter { model in
            let parts = Set(model.id.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
            guard parts.isDisjoint(with: otherWork), service != .openai || parts.isDisjoint(with: notChatting) else { return false }
            if let date = model.id.range(of: #"-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression), ids.contains(String(model.id[..<date.lowerBound])) { return false }
            return seen.insert(model.id).inserted
        }
    }
}

extension Account {
    /// The models that can write, newest first where the provider says how old they are.
    func writers() async throws -> [OfferedModel] {
        if service == .chatgpt { return try await planModels() }
        if service == .claudecode { return ClaudeCode.models.map { OfferedModel(id: $0, title: "Claude \($0.capitalized)") } }
        struct Item: Decodable { let id: String; let display_name, name: String?; let created: Double? }
        struct List: Decodable { let data: [Item] }
        let items = try JSONDecoder().decode(List.self, from: try await send(try await ready().request("models", service == .anthropic ? [URLQueryItem(name: "limit", value: "1000")] : []))).data
        let sorted = items.contains { $0.created == nil } ? items : items.sorted { $0.created! > $1.created! }
        return OfferedModel.writers(sorted.map { item in
            OfferedModel(id: item.id.hasPrefix("models/") ? String(item.id.dropFirst(7)) : item.id, title: item.display_name ?? (service == .openrouter ? item.name : nil))
        }, from: service)
    }
}

/// The models of all connected providers, and the one chosen for Ask.
@MainActor @Observable
final class ModelCatalog {
    static let shared = ModelCatalog()

    struct Choice: Identifiable, Hashable {
        let model: AskModel, title: String
        var id: AskModel { model }
    }
    struct Group: Identifiable { let title: String; var choices: [Choice]; var id: String { title } }

    private(set) var groups: [Group] = []
    /// Always what is really asked: the one picked in Ask while it can answer, otherwise what the settings say.
    var current: AskModel { picked.flatMap { $0.canAnswer ? $0 : nil } ?? .standard }
    private var picked: AskModel?
    private(set) var isLoading = false
    /// Providers whose list couldn't be loaded.
    private(set) var unreachable: [String] = []
    /// Without a provider there is nothing to choose from.
    var hasProviders: Bool { groups.contains { $0.choices.contains { $0.model.place == .api } } }
    /// The provider picked in Ask, if it isn't the one from the settings.
    var ownService: Service? { picked.flatMap { $0.canAnswer && $0.service != AskModel.standard.service ? $0.service : nil } }

    private static let listsKey = "offeredModels", pickedKey = "askModel"
    @ObservationIgnored private var lists: [String: [OfferedModel]]
    @ObservationIgnored private var loadedAt: [Service: Date] = [:]

    private init() {
        lists = UserDefaults.standard.data(forKey: Self.listsKey).flatMap { try? JSONDecoder().decode([String: [OfferedModel]].self, from: $0) } ?? [:]
        picked = UserDefaults.standard.data(forKey: Self.pickedKey).flatMap { try? JSONDecoder().decode(AskModel.self, from: $0) }
        refresh()
    }

    func pick(_ model: AskModel) {
        // Whoever goes back to what the settings say follows them again.
        picked = model == .standard ? nil : model
        UserDefaults.standard.set(picked.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.pickedKey)
    }

    /// The name to show for a model.
    func title(of model: AskModel) -> String {
        switch model.place {
        case .device: "Apple Intelligence"
        case .mac: tr("My Mac")
        case .api: model.service.flatMap { lists[$0.rawValue]?.first { $0.id == model.name }?.title } ?? model.name
        }
    }

    /// Looks again at which providers are connected. The settings may have changed.
    func refresh() {
        let accounts = Self.connected
        let current = current
        var own: [Choice] = []
        if Assistant.isAvailable { own.append(Choice(model: AskModel(place: .device), title: title(of: AskModel(place: .device)))) }
        #if os(iOS)
        if MacLink.shared.paired != nil { own.append(Choice(model: AskModel(place: .mac), title: title(of: AskModel(place: .mac)))) }
        #endif
        groups = (own.isEmpty ? [] : [Group(title: tr("Your devices"), choices: own)]) + accounts.compactMap { account in
            var names = (lists[account.service.rawValue] ?? []).map(\.id)
            for name in [account.textModel, current.service == account.service ? current.name : ""] where !name.isEmpty && !names.contains(name) { names.insert(name, at: 0) }
            let choices = names.map { name in Choice(model: .provider(account.service, name), title: title(of: .provider(account.service, name))) }
            return choices.isEmpty ? nil : Group(title: account.service.name, choices: choices)
        }
    }

    /// Asks the providers what they offer, at most once an hour.
    func load() async {
        refresh()
        let accounts = Self.connected.filter { loadedAt[$0.service].map { $0.timeIntervalSinceNow < -3_600 } ?? true }
        guard !accounts.isEmpty, !isLoading else { return }
        isLoading = true; unreachable = []
        await withTaskGroup(of: (Service, [OfferedModel]?).self) { tasks in
            for account in accounts { tasks.addTask { (account.service, try? await account.writers()) } }
            for await (service, found) in tasks {
                if let found { lists[service.rawValue] = found; loadedAt[service] = .now } else { unreachable.append(service.name) }
            }
        }
        isLoading = false
        UserDefaults.standard.set(try? JSONEncoder().encode(lists), forKey: Self.listsKey)
        refresh()
    }

    private static var connected: [Account] { Service.allCases.filter { $0.can(.writing) }.compactMap(Account.saved).filter(\.isUsable) }

    /// A list that was loaded elsewhere, for its names.
    func remember(_ found: [OfferedModel], from service: Service) { lists[service.rawValue] = found; loadedAt[service] = .now; refresh() }
    func known(_ service: Service) -> [OfferedModel] { lists[service.rawValue] ?? [] }
}
