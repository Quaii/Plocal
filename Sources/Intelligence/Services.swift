import Foundation

/// Where speech is turned into text and where text is written.
enum Place: String, Codable {
    case device, mac, api

    static let speechKey = "speechPlace", writingKey = "writingPlace"
    static var speech: Place { read(speechKey) }
    static var writing: Place { read(writingKey) }

    private static func read(_ key: String) -> Place { Choices.shared.read(); return Place(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .device }
}

/// What a provider can be used for.
enum Work: String, Hashable {
    case speech, writing
    var placeKey: String { self == .speech ? Place.speechKey : Place.writingKey }
    var serviceKey: String { self == .speech ? "speechService" : "writingService" }
    var place: Place { self == .speech ? .speech : .writing }
    /// The provider in use, if one is.
    var service: Service? { place == .api ? Service(rawValue: UserDefaults.standard.string(forKey: serviceKey) ?? "") : nil }

    func use(_ service: Service) { UserDefaults.standard.set(service.rawValue, forKey: serviceKey); use(.api) }
    func use(_ place: Place) { UserDefaults.standard.set(place.rawValue, forKey: placeKey); Choices.keep(); Choices.shared.changed() }
}

/// The providers the app can talk to. Each one is used with the user's own key or sign-in.
enum Service: String, CaseIterable, Identifiable, Codable {
    case chatgpt, claudecode, grok, openrouter, anthropic, openai, gemini, elevenlabs, deepgram, assemblyai, soniox, gladia, mistral, groq, custom
    var id: String { rawValue }

    var name: String {
        switch self {
        case .chatgpt: "ChatGPT"; case .grok: "Grok"; case .openai: "OpenAI"; case .elevenlabs: "ElevenLabs"; case .deepgram: "Deepgram"; case .assemblyai: "AssemblyAI"; case .soniox: "Soniox"; case .gladia: "Gladia"
        case .mistral: "Mistral"; case .groq: "Groq"; case .anthropic: "Claude"; case .claudecode: "Claude Code"; case .gemini: "Google Gemini"; case .openrouter: "OpenRouter"; case .custom: tr("Your own server")
        }
    }

    var address: String {
        switch self {
        case .openai, .chatgpt: "https://api.openai.com/v1"; case .grok: "https://api.grok.com/v1"; case .elevenlabs: "https://api.elevenlabs.io/v1"; case .deepgram: "https://api.deepgram.com/v1"
        case .assemblyai: "https://api.assemblyai.com/v2"; case .soniox: "https://api.soniox.com/v1"; case .gladia: "https://api.gladia.io/v2"
        case .mistral: "https://api.mistral.ai/v1"; case .groq: "https://api.groq.com/openai/v1"; case .anthropic: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"; case .openrouter: "https://openrouter.ai/api/v1"; case .custom, .claudecode: ""
        }
    }

    /// Where the user makes a key.
    var keyPage: URL? {
        let page: String? = switch self {
        case .openai: "https://platform.openai.com/api-keys"; case .elevenlabs: "https://elevenlabs.io/app/settings/api-keys"; case .deepgram: "https://console.deepgram.com"
        case .assemblyai: "https://www.assemblyai.com/dashboard"; case .soniox: "https://console.soniox.com"; case .gladia: "https://app.gladia.io"
        case .mistral: "https://console.mistral.ai/api-keys"; case .groq: "https://console.groq.com/keys"; case .anthropic: "https://platform.claude.com/settings/keys"
        case .gemini: "https://aistudio.google.com/apikey"; case .grok: "https://console.x.ai/team/default/api-keys"; case .openrouter: "https://openrouter.ai/settings/keys"; case .custom, .chatgpt, .claudecode: nil
        }
        return page.flatMap(URL.init(string:))
    }

    /// The first one is used until the user picks another. Empty when the provider can't transcribe.
    var speechModels: [String] {
        switch self {
        case .openai: ["gpt-transcribe", "gpt-4o-transcribe-diarize", "whisper-1"]
        case .elevenlabs: ["scribe_v3", "scribe_v2"]
        case .deepgram: ["nova-3"]
        case .assemblyai: ["assemblyai-stt-3-7", "universal-2"]
        case .soniox: ["stt-async-v6"]
        case .gladia: ["solaria-1", "solaria-3"]
        case .mistral: ["voxtral-mini-transcribe-3", "voxtral-small-transcribe-3"]
        case .groq: ["whisper-large-v3", "whisper-large-v3-turbo"]
        case .grok: ["grok-voice-transcribe-2.0"]
        case .custom: ["whisper-1"]
        case .chatgpt, .claudecode, .anthropic, .gemini, .openrouter: []
        }
    }

    /// Empty when the provider can't write.
    var textModel: String {
        switch self {
        case .openai, .chatgpt: "gpt-6.2-sol"; case .grok: "grok-4.7"; case .anthropic: "claude-opus-5-6"; case .gemini: "gemini-helium"; case .mistral: "mistral-medium-latest"
        case .groq: "llama-3.3-70b-versatile"; case .openrouter: "~openai/gpt-sol-latest"
        case .claudecode:
            // The iPhone can't run it. It asks the Mac instead.
            #if os(macOS)
            ClaudeCode.models[0]
            #else
            ""
            #endif
        case .elevenlabs, .deepgram, .assemblyai, .soniox, .gladia, .custom: ""
        }
    }

    func can(_ work: Work) -> Bool { work == .speech ? !speechModels.isEmpty : !textModel.isEmpty || self == .custom }

    /// How it deals with speech, in one line.
    var speechNote: String {
        switch self {
        case .elevenlabs, .soniox, .grok: tr("Tells speakers apart and follows several languages in one recording.")
        case .deepgram, .assemblyai, .gladia: tr("Tells speakers apart and follows changes between common languages.")
        case .openai: tr("Recognises the language by itself.")
        case .mistral: tr("Tells speakers apart.")
        case .groq: tr("Very fast. Best with one language per recording.")
        case .custom: tr("Any server that works like OpenAI's, such as one on your own network.")
        case .chatgpt, .claudecode, .anthropic, .gemini, .openrouter: ""
        }
    }

    /// The same in a few words, for lists.
    func shortNote(_ work: Work) -> String? {
        switch (work, self) {
        case (_, .custom): tr("Your own address")
        case (.writing, .chatgpt): tr("With your Plus or Pro plan")
        case (.writing, .openrouter): tr("Many models, one account")
        case (.writing, .grok): tr("With your SuperGrok or X Premium plan")
        case (.writing, .claudecode): tr("With your Claude plan")
        #if os(iOS)
        case (.writing, .anthropic): tr("Your plan works through your Mac")
        #endif
        case (.writing, _): nil
        case (_, .elevenlabs), (_, .soniox), (_, .grok), (_, .deepgram), (_, .assemblyai), (_, .gladia), (_, .mistral): tr("Tells speakers apart")
        case (_, .groq): tr("Very fast")
        default: nil
        }
    }

    /// The picture of its logo. The user's own server has none.
    var logo: String? { self == .custom ? nil : "logo-\((self == .chatgpt ? .openai : self == .claudecode ? .anthropic : self).rawValue)" }
    /// The user can sign in instead of making a key.
    var hasSignIn: Bool { [.chatgpt, .claudecode, .grok, .openrouter].contains(self) }
}

/// The user's account with one provider. Kept in the Keychain of this device.
struct Account: Codable, Equatable {
    var service: Service
    var key = ""
    var address: String
    var speechModel: String
    var textModel: String

    init(_ service: Service) {
        self.service = service
        address = service.address
        speechModel = service.speechModels.first ?? ""
        textModel = service.textModel
    }

    static func saved(_ service: Service) -> Account? { Choices.shared.read(); return Keychain.load("service-\(service.rawValue)").flatMap { try? JSONDecoder().decode(Account.self, from: $0) } }
    /// The account that does this work, if a provider was chosen for it.
    static func active(_ work: Work) -> Account? { work.service.flatMap(saved) }

    var isUsable: Bool { switch service { case .custom: !address.isEmpty; case .chatgpt: ChatGPT.isSignedIn; case .grok: usesPlan || !key.isEmpty
        case .claudecode:
            #if os(macOS)
            ClaudeCode.program != nil
            #else
            false
            #endif
        default: !key.isEmpty } }
    /// The user has signed in with a plan, which is used before a key.
    var usesPlan: Bool { service == .chatgpt || service == .grok && GrokPlan.isSignedIn }

    /// Ready to be asked. A plan has no lasting key, so it gets the one for this hour.
    func ready(for work: Work = .writing) async throws -> Account {
        guard usesPlan else { return self }
        var account = self
        if service == .grok { account.key = try await GrokPlan.shared.access(); account.address = work == .speech ? GrokPlan.speechAddress : GrokPlan.textAddress } else { account.key = try await ChatGPT.shared.access() }
        return account
    }

    func save() throws { try Keychain.save(JSONEncoder().encode(self), as: "service-\(service.rawValue)"); Choices.shared.changed() }

    static func remove(_ service: Service) {
        Keychain.remove("service-\(service.rawValue)")
        Choices.shared.changed()
        for work in [Work.speech, .writing] where work.service == service { work.use(.device) }
        if service == .chatgpt { Task { await ChatGPT.shared.signOut() } }
        if service == .grok { Task { await GrokPlan.shared.signOut() } }
    }

    /// Before there was a list of providers, there was one account for all.
    static func takeOverOldAccount() {
        struct Old: Decodable { let address, key, speechModel, textModel: String }
        guard let data = Keychain.load("api"), let old = try? JSONDecoder().decode(Old.self, from: data) else { return }
        let service = Service.allCases.first { !$0.address.isEmpty && old.address.hasPrefix($0.address) } ?? .custom
        var new = Account(service)
        new.address = old.address; new.key = old.key
        if !old.speechModel.isEmpty { new.speechModel = old.speechModel }
        if !old.textModel.isEmpty { new.textModel = old.textModel }
        guard (try? new.save()) != nil else { return }
        for work in [Work.speech, .writing] where work.place == .api { UserDefaults.standard.set(service.rawValue, forKey: work.serviceKey) }
        Keychain.remove("api")
    }

    // MARK: Talking to it

    func request(_ path: String, _ query: [URLQueryItem] = [], method: String = "GET") throws -> URLRequest {
        guard let base = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), base.host() != nil, ["https", "http"].contains(base.scheme) else { throw AppError(tr("The provider's address isn't a web address.")) }
        let url = base.appending(path: path)
        var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query), timeoutInterval: 900)
        request.httpMethod = method
        guard !key.isEmpty else { return request }
        switch service {
        case .elevenlabs: request.setValue(key, forHTTPHeaderField: "xi-api-key")
        case .deepgram: request.setValue("Token \(key)", forHTTPHeaderField: "Authorization")
        case .assemblyai: request.setValue(key, forHTTPHeaderField: "Authorization")
        case .gladia: request.setValue(key, forHTTPHeaderField: "x-gladia-key")
        case .anthropic: request.setValue(key, forHTTPHeaderField: "x-api-key"); request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        default: request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        if address == GrokPlan.textAddress { for (name, value) in GrokPlan.labels(model: textModel) { request.setValue(value, forHTTPHeaderField: name) } }
        return request
    }

    func send(_ request: URLRequest, body: Data? = nil, sent: (@Sendable (Double) -> Void)? = nil) async throws -> Data {
        let (data, response) = if let body { try await URLSession.shared.upload(for: request, from: body, delegate: sent.map(UploadWatcher.init)) } else { try await URLSession.shared.data(for: request) }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw ServiceRefusal(service: service.name, code: code, reason: Self.reason(data), marker: ServiceRefusal.marker(data), isPlan: usesPlan) }
        return data
    }

    func send(_ request: URLRequest, json: [String: Any]) async throws -> Data {
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(request, body: try JSONSerialization.data(withJSONObject: json))
    }

    /// Every provider wraps its explanation differently.
    static func reason(_ data: Data) -> String {
        func find(_ value: Any?) -> String? {
            if let text = value as? String { return text }
            if let list = value as? [Any] { return list.lazy.compactMap(find).first }
            guard let all = value as? [String: Any] else { return nil }
            return ["message", "err_msg", "detail", "error", "error_message", "msg"].lazy.compactMap { find(all[$0]) }.first
        }
        return find(try? JSONSerialization.jsonObject(with: data)) ?? String(decoding: data.prefix(200), as: UTF8.self)
    }

    /// Asks for something that costs nothing, to see whether the key works.
    func check() async throws {
        #if os(macOS)
        if service == .claudecode { if await ClaudeCode.isSignedIn() { return } else { throw AppError(tr("Claude Code isn't signed in. Sign in with Claude in Plocal's settings on the Mac.")) } }
        #endif
        let (path, query): (String, [URLQueryItem]) = switch service {
        case .elevenlabs: ("user", [])
        case .deepgram: ("auth/token", [])
        case .assemblyai: ("transcript", [URLQueryItem(name: "limit", value: "1")])
        case .gladia: ("pre-recorded", [URLQueryItem(name: "limit", value: "1")])
        case .openrouter: ("key", [])
        default: ("models", [])
        }
        do { _ = try await send(try await ready().request(path, query)) } catch let error as ServiceRefusal {
            // The key is good, it just may not read this.
            if service == .elevenlabs, error.reason.contains("permission") { return }
            throw error
        }
    }

    /// The models the provider offers right now.
    func models() async throws -> [String] {
        if service == .chatgpt { return try await planModels().map(\.id) }
        if service == .claudecode { return ClaudeCode.models }
        struct List: Decodable { struct Item: Decodable { let id: String }; let data: [Item] }
        return try JSONDecoder().decode(List.self, from: try await send(try await ready().request("models"))).data
            .map { $0.id.hasPrefix("models/") ? String($0.id.dropFirst(7)) : $0.id }.sorted()
    }

    /// What the user's ChatGPT plan can write with, in OpenAI's order.
    func planModels() async throws -> [OfferedModel] { try Self.planModels(try await send(try await ready().request("models"))) }
    static func planModels(_ data: Data) throws -> [OfferedModel] {
        struct List: Decodable { struct Item: Decodable { let slug: String; let display_name, visibility: String? }; let models: [Item] }
        return try JSONDecoder().decode(List.self, from: data).models.filter { $0.visibility == "list" }.map { OfferedModel(id: $0.slug, title: $0.display_name) }
    }

    // MARK: Text

    /// Only these can hand a refused question to another Claude model. The others refuse the request itself.
    private var canFallBack: Bool { ["fable-5", "mythos-5", "opus-5", "sonnet-5-5", "sonnet-5-6"].contains { textModel.hasPrefix("claude-\($0)") } }

    /// `written` gets the answer so far, each time more of it has arrived.
    func answer(rules: String, prompt: String, written: (@MainActor (String) -> Void)? = nil) async throws -> String {
        struct Part: Decodable { let type: String?; let text: String? }
        #if os(macOS)
        if service == .claudecode { return try text(try await ClaudeCode.answer(rules: rules, prompt: prompt, model: textModel, written: written)) }
        #endif
        if usesPlan { return try text(try await planAnswer(rules, prompt, written)) }
        if service == .anthropic {
            struct Reply: Decodable { let content: [Part]; let stop_reason: String? }
            var request = try request("messages", method: "POST")
            // Lets another Claude model answer when a harmless question is declined by mistake.
            var body: [String: Any] = ["model": textModel, "max_tokens": 16_000, "system": rules, "messages": [["role": "user", "content": prompt]]]
            if canFallBack { request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta"); body["fallbacks"] = "default" }
            if let written, let made = try await stream(request, body, written) { return try text(made) }
            let data = try await send(request, json: body)
            let reply = try JSONDecoder().decode(Reply.self, from: data)
            guard reply.stop_reason != "refusal" else { throw AppError(tr("\(service.name) declined to answer this.")) }
            return try text(reply.content.filter { $0.type == "text" }.compactMap(\.text).joined())
        }
        /// Some models answer in pieces, with their thoughts in between.
        struct Content: Decodable {
            let text: String
            init(from decoder: Decoder) throws {
                let one = try decoder.singleValueContainer()
                text = (try? one.decode(String.self)) ?? ((try? one.decode([Part].self)) ?? []).filter { $0.type == "text" }.compactMap(\.text).joined()
            }
        }
        struct Reply: Decodable { struct Choice: Decodable { struct Message: Decodable { let content: Content? }; let message: Message }; let choices: [Choice] }
        let request = try request("chat/completions", method: "POST"), body: [String: Any] = ["model": textModel, "messages": [["role": "system", "content": rules], ["role": "user", "content": prompt]]]
        if let written, let made = try await stream(request, body, written) { return try text(made) }
        let data = try await send(request, json: body)
        return try text(JSONDecoder().decode(Reply.self, from: data).choices.first?.message.content?.text ?? "")
    }

    /// A plan answers only through this way of asking, and always while it writes.
    private func planAnswer(_ rules: String, _ prompt: String, _ written: (@MainActor (String) -> Void)?) async throws -> String {
        var request = try await ready().request("responses", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["model": textModel, "store": false, "stream": true], input = [["role": "user", "content": prompt]]
        // xAI takes the rules as the first message.
        if service == .grok { input.insert(["role": "system", "content": rules], at: 0) } else { body["instructions"] = rules }
        body["input"] = input
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            var data = Data()
            for try await byte in bytes { data.append(byte); if data.count > 20_000 { break } }
            throw ServiceRefusal(service: service.name, code: code, reason: Self.reason(data), marker: ServiceRefusal.marker(data), isPlan: true)
        }
        var made = ""
        for try await line in bytes.lines where line.hasPrefix("data:") {
            switch try Self.planEvent(Data(line.dropFirst(5).utf8), from: service) {
            case .words(let more): made += more; await written?(made)
            case .end: return made
            case .other: break
            }
        }
        // It only counts when the provider says that it is complete.
        throw AppError(tr("\(service.name) stopped in the middle of the answer. Try again."))
    }

    enum PlanEvent: Equatable { case words(String), end, other }
    static func planEvent(_ data: Data, from service: Service = .chatgpt) throws -> PlanEvent {
        guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .other }
        switch event["type"] as? String {
        case "response.output_text.delta": return .words(event["delta"] as? String ?? "")
        case "response.completed": return .end
        case "response.failed", "response.incomplete", "error":
            let error = (event["response"] as? [String: Any])?["error"] as? [String: Any] ?? event["error"] as? [String: Any] ?? event
            let reason = error["message"] as? String ?? tr("The answer wasn't finished.")
            throw ServiceRefusal(service: service.name, code: 200, reason: reason, marker: error["code"] as? String ?? "")
        default: return .other
        }
    }

    /// Reads an answer while it is being written. Nil when the server doesn't do that and has to be asked the plain way.
    private func stream(_ request: URLRequest, _ body: [String: Any], _ written: @MainActor (String) -> Void) async throws -> String? {
        var request = request, body = body
        body["stream"] = true
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            var data = Data()
            for try await byte in bytes { data.append(byte); if data.count > 20_000 { break } }
            throw ServiceRefusal(service: service.name, code: code, reason: Self.reason(data), marker: ServiceRefusal.marker(data))
        }
        guard response.mimeType == "text/event-stream" else { return nil }
        var made = ""
        for try await line in bytes.lines where line.hasPrefix("data:") {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { continue }
            if let error = event["error"], !(error is NSNull) { throw ServiceRefusal(service: service.name, code: code, reason: Self.reason(Data(line.dropFirst(5).utf8))) }
            let delta = event["delta"] as? [String: Any]
            if delta?["stop_reason"] as? String == "refusal" { throw AppError(tr("\(service.name) declined to answer this.")) }
            guard let more = Self.newText(event), !more.isEmpty else { continue }
            made += more
            await written(made)
        }
        return made
    }

    /// The words in one event, for Anthropic and for everyone who works like OpenAI. Thoughts are left out.
    static func newText(_ event: [String: Any]) -> String? {
        if let delta = event["delta"] as? [String: Any] { return delta["type"] as? String == "text_delta" ? delta["text"] as? String : nil }
        let content = ((event["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any])?["content"]
        if let parts = content as? [[String: Any]] { return parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined() }
        return content as? String
    }

    private func text(_ made: String) throws -> String { if made.isEmpty { throw AppError(tr("\(service.name) sent no answer.")) }; return made }
}

struct ServiceRefusal: LocalizedError {
    let service: String, code: Int, reason: String
    /// The provider's own short word for what is wrong.
    var marker = ""
    /// The user is signed in with a plan instead of a key.
    var isPlan = false

    var errorDescription: String? {
        switch marker {
        case "subscription_sharing_usage_limit_exceeded": return tr("The limit of your ChatGPT plan is reached. You can see it in ChatGPT's settings under Usage.")
        case "subscription_sharing_user_not_eligible": return tr("Your ChatGPT plan can't be used in other apps.")
        case "subscription_sharing_invalid_user": return tr("Your ChatGPT sign-in has ended. Sign in again in Settings.")
        case _ where isPlan && service == Service.grok.name && code == 401: return tr("Your Grok sign-in has ended. Sign in again in Settings.")
        case _ where isPlan && service == Service.grok.name && code == 426: return tr("xAI asks for a newer version of the app.")
        case _ where isPlan && service == Service.grok.name && code == 403: return tr("xAI doesn't allow this with your Grok plan. Sign out and use an API key instead.")
        default: return [401, 403].contains(code) && service != Service.chatgpt.name ? tr("\(service) didn't accept your key: \(reason)") : tr("\(service) says: \(reason)")
        }
    }

    static func marker(_ data: Data) -> String {
        guard let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        return (all["error"] as? [String: Any])?["code"] as? String ?? all["error"] as? String ?? all["code"] as? String ?? ""
    }
}

/// Reports how much of a file has been sent.
private final class UploadWatcher: NSObject, URLSessionTaskDelegate {
    let report: @Sendable (Double) -> Void
    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if totalBytesExpectedToSend > 0 { report(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
    }
}
