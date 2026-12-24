import Foundation

/// The user's own SuperGrok or X Premium plan. xAI gives open-source programs one shared sign-in for this, so its page may speak of Grok Build.
/// The app shows xAI's page with a short code and asks from time to time whether the user has allowed it.
actor GrokPlan {
    static let shared = GrokPlan()

    struct Session: Codable, Equatable { var access, refresh: String; var end: Date; var email: String? }
    struct Code: Decodable, Equatable { let device_code, user_code, verification_uri: String; let verification_uri_complete: String?; let expires_in, interval: Double? }
    enum Turn: Equatable { case wait, slower, refused, over }

    /// Signed-in requests go to these addresses only, never to one the user typed. A plan's text goes through the first, speech through the second.
    static let textAddress = "https://cli-chat-proxy.grok.com/v1", speechAddress = "https://api.x.ai/v1"

    /// What the address for text asks for: which kind of sign-in it is, and who is asking. The app says its own name.
    static func labels(model: String) -> [String: String] {
        let version = "1.0." + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0")
        return ["X-XAI-Token-Auth": "xai-grok-cli", "x-grok-client-identifier": "plocal", "x-grok-client-version": version, "x-grok-model-override": model, "User-Agent": "Plocal/\(version)"]
    }
    private static let client = "b1a00492-073a-47ea-816f-4c329264a828", scope = "openid profile email offline_access grok-cli:access api:access"
    private static let start = "https://auth.x.ai/oauth2/device/code", token = "https://auth.x.ai/oauth2/token", revoke = "https://auth.x.ai/oauth2/revoke", place = "grok-plan"
    private var renewing: Task<Session, Error>?

    static var session: Session? { Keychain.load(place).flatMap { try? JSONDecoder().decode(Session.self, from: $0) } }
    static var isSignedIn: Bool { session != nil }
    private static func save(_ session: Session) throws { try Keychain.save(JSONEncoder().encode(session), as: place) }

    private struct Reply: Decodable { let access_token: String; let refresh_token, id_token: String?; let expires_in: Double? }

    func signIn() async throws {
        let code: Code = try await Self.post(Self.start, [("client_id", Self.client), ("scope", Self.scope)])
        guard let page = Self.page(code) else { throw AppError(tr("The sign-in page couldn't be opened.")) }
        let made = try await SignIn.wait(on: page) { isClosed in try await Self.poll(code, isClosed: isClosed) }
        guard let refresh = made.refresh_token else { throw AppError(tr("The sign-in wasn't completed. Try again.")) }
        try Self.save(Session(access: made.access_token, refresh: refresh, end: .now.addingTimeInterval(made.expires_in ?? 900), email: made.id_token.flatMap(Self.email)))
    }

    /// The page with the code filled in. Only xAI's own.
    static func page(_ code: Code) -> URL? {
        guard let page = URL(string: code.verification_uri_complete ?? code.verification_uri), page.scheme == "https", let host = page.host(), host == "x.ai" || host.hasSuffix(".x.ai") else { return nil }
        return page
    }

    private static func poll(_ code: Code, isClosed: @Sendable () async -> Bool) async throws -> Reply {
        var pause = max(code.interval ?? 5, 1), last = 2
        let end = Date.now.addingTimeInterval(min(code.expires_in ?? 900, 1_800))
        while Date.now < end {
            try await Task.sleep(for: .seconds(pause))
            do {
                return try await post(token, [("grant_type", "urn:ietf:params:oauth:grant-type:device_code"), ("client_id", client), ("device_code", code.device_code)])
            } catch let refusal as ServiceRefusal {
                switch turn(refusal.marker) {
                case .wait: break
                case .slower: pause += 5
                case .refused: throw CancellationError()
                case .over: throw refusal.marker == "expired_token" ? AppError(tr("The sign-in took too long. Try again.")) : refusal
                }
            } catch is URLError {} // The connection may be back at the next try.
            // Whoever closes the page right after allowing it is still signed in.
            if await isClosed() { last -= 1; if last == 0 { throw CancellationError() } }
        }
        throw AppError(tr("The sign-in took too long. Try again."))
    }

    static func turn(_ marker: String) -> Turn {
        switch marker { case "authorization_pending": .wait; case "slow_down": .slower; case "access_denied": .refused; default: .over }
    }

    /// Only shown to the user, so it's enough that it came straight from xAI.
    static func email(_ token: String) -> String? {
        struct Claims: Decodable { let email: String? }
        let parts = token.split(separator: ".")
        return parts.count == 3 ? Data(base64URL: String(parts[1])).flatMap { try? JSONDecoder().decode(Claims.self, from: $0) }?.email : nil
    }

    /// Renewed shortly before it ends. Only one at a time, because every renewal ends the one before.
    func access() async throws -> String {
        guard let session = Self.session else { throw AppError(tr("Your Grok sign-in has ended. Sign in again in Settings.")) }
        if session.end.timeIntervalSinceNow > 120 { return session.access }
        if let renewing { return try await renewing.value.access }
        let work = Task { try await Self.renew(session) }
        renewing = work
        defer { renewing = nil }
        return try await work.value.access
    }

    private static func renew(_ old: Session) async throws -> Session {
        do {
            let made: Reply = try await post(token, [("grant_type", "refresh_token"), ("client_id", client), ("refresh_token", old.refresh)])
            let new = Session(access: made.access_token, refresh: made.refresh_token ?? old.refresh, end: .now.addingTimeInterval(made.expires_in ?? 900), email: old.email)
            try save(new)
            return new
        } catch let refusal as ServiceRefusal where refusal.marker == "invalid_grant" {
            Keychain.remove(place)
            throw AppError(tr("Your Grok sign-in has ended. Sign in again in Settings."))
        }
    }

    func signOut() async {
        guard let session = Self.session else { return }
        Keychain.remove(Self.place)
        let (request, body) = SignIn.form(Self.revoke, [("token", session.refresh), ("token_type_hint", "refresh_token"), ("client_id", Self.client)])
        let answer = try? await URLSession.shared.upload(for: request, from: body)
        if (answer?.1 as? HTTPURLResponse)?.statusCode != 200 { PlaudLog.write("xAI didn't confirm signing out") }
    }

    private static func post<Made: Decodable>(_ address: String, _ values: [(String, String)]) async throws -> Made {
        let (request, body) = SignIn.form(address, values)
        let (data, response) = try await URLSession.shared.upload(for: request, from: body)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw ServiceRefusal(service: Service.grok.name, code: code, reason: Account.reason(data), marker: ServiceRefusal.marker(data)) }
        return try JSONDecoder().decode(Made.self, from: data)
    }
}
