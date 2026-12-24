import AuthenticationServices
import CryptoKit
import Foundation
import Network
import Security

/// Signing in on a provider's own page. The page answers to an address on this device, which only listens until the answer is here.
enum SignIn {
    /// Random and safe to put into a web address.
    static func random() -> String { Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }).base64URL }
    /// What a provider gets first. Later the app shows the secret behind it, so nobody else can use the answer.
    static func challenge(_ secret: String) -> String { Data(SHA256.hash(data: Data(secret.utf8))).base64URL }

    static func page(_ address: String, _ values: [(String, String)]) -> URL {
        var parts = URLComponents(string: address)!
        // A plus would arrive as a space.
        parts.percentEncodedQuery = values.map { "\($0.0)=\(encoded($0.1))" }.joined(separator: "&")
        return parts.url!
    }

    static func form(_ address: String, _ values: [(String, String)]) -> (URLRequest, Data) {
        var request = URLRequest(url: URL(string: address)!, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        return (request, Data(values.map { "\($0.0)=\(encoded($0.1))" }.joined(separator: "&").utf8))
    }

    private static func encoded(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .init(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"))! }

    /// Shows the page and waits for its answer. `page` gets the address to answer to.
    @MainActor static func ask(path: String, _ page: (String) -> URL) async throws -> (answer: [String: String], address: String) {
        #if os(iOS)
        // Some sign-ins go through another app for a moment.
        let time = BackgroundTime()
        defer { time.end() }
        #endif
        let door = AnswerDoor(path: path)
        let port = try await door.open()
        defer { door.close() }
        let address = "http://127.0.0.1:\(port)\(path)", browser = SignInBrowser()
        guard browser.show(page(address), closed: { door.close() }) else { throw AppError(tr("The sign-in page couldn't be opened.")) }
        defer { browser.close() }
        return (try await door.answer(), address)
    }

    /// Shows a page that can't answer by itself. `work` finds out what happened there and is told whether the user has closed it.
    @MainActor static func wait<Made: Sendable>(on page: URL, _ work: @Sendable (@escaping @Sendable () async -> Bool) async throws -> Made) async throws -> Made {
        #if os(iOS)
        let time = BackgroundTime()
        defer { time.end() }
        #endif
        let browser = SignInBrowser(), closed = Flag()
        guard browser.show(page, closed: { Task { await closed.set() } }) else { throw AppError(tr("The sign-in page couldn't be opened.")) }
        defer { browser.close() }
        return try await work { await closed.isSet }
    }

    private actor Flag { private(set) var isSet = false; func set() { isSet = true } }
}

extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    init?(base64URL text: String) {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}

@MainActor private final class SignInBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func show(_ url: URL, closed: @escaping @Sendable () -> Void) -> Bool {
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "localplaud") { _, _ in closed() }
        session.presentationContextProvider = self
        self.session = session
        return session.start()
    }

    func close() { session?.cancel(); session = nil }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            #if os(iOS)
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
            #else
            NSApp.keyWindow ?? ASPresentationAnchor()
            #endif
        }
    }
}

/// A web server for a single request. It can only be reached from this device.
final class AnswerDoor: @unchecked Sendable {
    private let path: String
    private let queue = DispatchQueue(label: "local.plaud.signin")
    private var listener: NWListener?
    private var opening: CheckedContinuation<UInt16, Error>?
    private var waiting: CheckedContinuation<[String: String], Error>?
    private var result: Result<[String: String], Error>?

    init(path: String) { self.path = path }

    func open() async throws -> UInt16 {
        let setup = NWParameters.tcp
        setup.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: setup)
        return try await withCheckedThrowingContinuation { made in
            queue.async { [self] in
                self.listener = listener
                opening = made
                listener.newConnectionHandler = { [weak self] in self?.receive($0) }
                listener.stateUpdateHandler = { [weak self] state in
                    guard let self, let opening = self.opening else { return }
                    switch state {
                    case .ready: self.opening = nil; opening.resume(returning: listener.port?.rawValue ?? 0)
                    case .failed(let error), .waiting(let error): self.opening = nil; opening.resume(throwing: error)
                    default: break
                    }
                }
                listener.start(queue: queue)
            }
        }
    }

    func answer() async throws -> [String: String] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { made in queue.async { [self] in if let result { made.resume(with: result) } else { waiting = made } } }
        } onCancel: { close() }
    }

    /// Whoever still waits is told that there won't be an answer.
    func close() { queue.async { [self] in listener?.cancel(); listener = nil; end(.failure(CancellationError())) } }

    private func end(_ new: Result<[String: String], Error>) {
        guard result == nil else { return }
        result = new
        waiting?.resume(with: new)
        waiting = nil
    }

    private func receive(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isOver, error in
            guard let self else { return connection.cancel() }
            let all = before + (data ?? Data())
            guard let line = all.range(of: Data("\r\n".utf8)) else {
                if isOver || error != nil || all.count > 65_536 { connection.cancel() } else { self.read(connection, all) }
                return
            }
            let values = Self.values(String(decoding: all[..<line.lowerBound], as: UTF8.self), path: self.path)
            let body = values == nil ? "" : "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width\"><body style=\"font:600 20px -apple-system;text-align:center;padding-top:35vh;color-scheme:light dark\">\(tr("You can go back to Plocal."))"
            let head = "HTTP/1.1 \(values == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in
                connection.cancel()
                if let values { self.queue.async { self.end(.success(values)) } }
            })
        }
    }

    /// The values in the first line of a request, such as "GET /answer?code=1 HTTP/1.1". Nil for any other page.
    static func values(_ line: String, path: String) -> [String: String]? {
        let parts = line.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", let address = URLComponents(string: String(parts[1])), address.path == path else { return nil }
        let items = (address.percentEncodedQuery ?? "").split(separator: "&").map { $0.split(separator: "=", maxSplits: 1).map { $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "" } }
        return Dictionary(items.map { ($0[0], $0.count > 1 ? $0[1] : "") }) { first, _ in first }
    }
}

// MARK: ChatGPT

/// The user's own ChatGPT plan, through OpenAI's sign-in for programs that run on the user's device. It can write, but not transcribe.
actor ChatGPT {
    static let shared = ChatGPT()

    struct Tokens: Codable, Equatable { var access, refresh, id: String; var end: Date }
    struct Session: Codable, Equatable {
        /// OpenAI gives every user's app an id of its own, which stays the same after signing out.
        let client, subject: String
        var email: String?
        var tokens: Tokens?
    }

    static let usage = URL(string: "https://chatgpt.com/settings/usage")!
    private static let page = "https://auth.openai.com/api/accounts/authorize", token = "https://auth.openai.com/api/accounts/oauth/token", revoke = "https://auth.openai.com/api/accounts/oauth/revoke"
    private static let keys = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
    private static let resource = "https://api.openai.com/v1", plan = "chatgpt.tokens.use.direct", newApp = "dynamic_agent_client", place = "chatgpt"
    private var renewing: Task<Tokens, Error>?

    static var session: Session? { Keychain.load(place).flatMap { try? JSONDecoder().decode(Session.self, from: $0) } }
    static var isSignedIn: Bool { session?.tokens != nil }
    private static func save(_ session: Session) throws {
        let wasSignedIn = isSignedIn
        try Keychain.save(JSONEncoder().encode(session), as: place)
        if isSignedIn != wasSignedIn { Choices.shared.changed() }
    }

    /// Tells OpenAI this device from the user's others. It says nothing about the user.
    private static func host() throws -> String {
        if let known = Keychain.load("chatgpt-host") { return String(decoding: known, as: UTF8.self) }
        let new = "urn:uuid:\(UUID().uuidString.lowercased())"
        try Keychain.save(Data(new.utf8), as: "chatgpt-host")
        return new
    }

    /// The values for the sign-in page. A known account is asked for again by its own id.
    static func question(known: Session?, host: String, address: String, state: String, nonce: String, challenge: String) -> [(String, String)] {
        var values = [("client_id", known?.client ?? newApp), ("ext_agent_host_id", host), ("response_type", "code"), ("redirect_uri", address),
                      ("scope", "openid profile email offline_access resource.invoke \(plan)"), ("resource", resource), ("state", state), ("nonce", nonce),
                      ("code_challenge_method", "S256"), ("code_challenge", challenge)]
        if known == nil { values.append(("agent_name_hint", "Plocal")) }
        if let id = known?.tokens?.id { values.append(("id_token_hint", id)) }
        if let email = known?.email { values.append(("login_hint", email)) }
        return values
    }

    /// Signs in, with the account from last time unless another one is wanted.
    func signIn(another: Bool = false) async throws {
        let known = another ? nil : Self.session
        let state = SignIn.random(), nonce = SignIn.random(), secret = SignIn.random(), host = try Self.host()
        let (answer, address) = try await SignIn.ask(path: "/auth/callback") { address in
            SignIn.page(Self.page, Self.question(known: known, host: host, address: address, state: state, nonce: nonce, challenge: SignIn.challenge(secret)))
        }
        let (code, client) = try Self.read(answer, state: state, known: known?.client)
        struct Reply: Decodable { let access_token, id_token: String; let refresh_token, scope: String?; let expires_in: Double? }
        let made: Reply = try await Self.post(Self.token, [("grant_type", "authorization_code"), ("client_id", client), ("code", code), ("code_verifier", secret), ("redirect_uri", address), ("resource", Self.resource)])
        let (list, _) = try await URLSession.shared.data(from: Self.keys)
        let person = try IDToken.read(made.id_token, keys: list, client: client, nonce: nonce)
        guard known == nil || known?.subject == person.sub else { throw AppError(tr("This is another ChatGPT account than before.")) }
        guard (made.scope ?? "").split(separator: " ").contains(Substring(Self.plan)), let refresh = made.refresh_token else { throw AppError(tr("ChatGPT didn't allow Plocal to use your plan.")) }
        try Self.save(Session(client: client, subject: person.sub, email: person.email, tokens: Tokens(access: made.access_token, refresh: refresh, id: made.id_token, end: .now.addingTimeInterval(made.expires_in ?? 3_600))))
    }

    /// The code from the answer, and the id the app has with this account.
    static func read(_ answer: [String: String], state: String, known: String?) throws -> (code: String, client: String) {
        guard answer["state"] == state else { throw AppError(tr("The answer didn't belong to this sign-in. Try again.")) }
        if let error = answer["error"] {
            if error == "access_denied" { throw CancellationError() }
            throw AppError(tr("\("ChatGPT") says: \(answer["error_description"] ?? error)"))
        }
        let given = answer["client_id"]
        guard let code = answer["code"], let client = known ?? given, client != newApp, given == nil || given == client else { throw AppError(tr("The sign-in wasn't completed. Try again.")) }
        return (code, client)
    }

    /// Valid for an hour, then renewed. Only one at a time, because every renewal ends the one before.
    func access() async throws -> String {
        guard let session = Self.session, let tokens = session.tokens else { throw AppError(tr("Sign in with ChatGPT in Settings first.")) }
        if tokens.end.timeIntervalSinceNow > 120 { return tokens.access }
        if let renewing { return try await renewing.value.access }
        let work = Task { try await Self.renew(session, tokens) }
        renewing = work
        defer { renewing = nil }
        return try await work.value.access
    }

    private static func renew(_ session: Session, _ old: Tokens) async throws -> Tokens {
        struct Reply: Decodable { let access_token: String; let refresh_token, id_token: String?; let expires_in: Double? }
        do {
            let made: Reply = try await post(token, [("grant_type", "refresh_token"), ("client_id", session.client), ("refresh_token", old.refresh), ("resource", resource)])
            let new = Tokens(access: made.access_token, refresh: made.refresh_token ?? old.refresh, id: made.id_token ?? old.id, end: .now.addingTimeInterval(made.expires_in ?? 3_600))
            var session = session
            session.tokens = new
            try save(session)
            return new
        } catch let refusal as ServiceRefusal where ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token"].contains(where: { refusal.marker.contains($0) }) {
            var session = session
            session.tokens = nil
            try save(session)
            throw AppError(tr("Your ChatGPT sign-in has ended. Sign in again in Settings."))
        }
    }

    /// Ends the sign-in here and at OpenAI. The app's id with the account is kept for the next time.
    func signOut() async {
        guard var session = Self.session, let tokens = session.tokens else { return }
        session.tokens = nil
        try? Self.save(session)
        let (request, body) = SignIn.form(Self.revoke, [("token", tokens.refresh), ("token_type_hint", "refresh_token"), ("client_id", session.client)])
        for wait in [0.0, 2, 5] {
            try? await Task.sleep(for: .seconds(wait))
            if let (_, response) = try? await URLSession.shared.upload(for: request, from: body), let code = (response as? HTTPURLResponse)?.statusCode, code < 500 { return }
        }
        PlaudLog.write("ChatGPT didn't confirm signing out")
    }

    private static func post<Reply: Decodable>(_ address: String, _ values: [(String, String)]) async throws -> Reply {
        let (request, body) = SignIn.form(address, values)
        let (data, response) = try await URLSession.shared.upload(for: request, from: body)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw ServiceRefusal(service: "ChatGPT", code: code, reason: Account.reason(data), marker: ServiceRefusal.marker(data)) }
        return try JSONDecoder().decode(Reply.self, from: data)
    }
}

/// OpenAI's signed note about who signed in.
struct IDToken: Decodable {
    let sub: String
    var email: String?

    static func read(_ token: String, keys: Data, client: String, nonce: String, now: Date = .now) throws -> IDToken {
        struct Head: Decodable { let alg: String; let kid: String? }
        struct Claims: Decodable {
            let iss, sub: String, nonce, email: String?, exp: Double, aud: [String]
            enum Keys: String, CodingKey { case iss, sub, nonce, email, exp, aud }
            init(from decoder: Decoder) throws {
                let all = try decoder.container(keyedBy: Keys.self)
                iss = try all.decode(String.self, forKey: .iss); sub = try all.decode(String.self, forKey: .sub); exp = try all.decode(Double.self, forKey: .exp)
                nonce = try all.decodeIfPresent(String.self, forKey: .nonce); email = try all.decodeIfPresent(String.self, forKey: .email)
                aud = try (try? all.decode([String].self, forKey: .aud)) ?? [all.decode(String.self, forKey: .aud)]
            }
        }
        struct List: Decodable { struct Key: Decodable { let kty: String; let kid, n, e: String? }; let keys: [Key] }
        let wrong = AppError(tr("ChatGPT's answer couldn't be verified. Try again."))
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let head = Data(base64URL: parts[0]).flatMap({ try? JSONDecoder().decode(Head.self, from: $0) }), head.alg == "RS256",
              let body = Data(base64URL: parts[1]), let signature = Data(base64URL: parts[2]),
              let key = try JSONDecoder().decode(List.self, from: keys).keys.first(where: { $0.kty == "RSA" && $0.kid == head.kid }),
              let n = key.n.flatMap(Data.init(base64URL:)), let e = key.e.flatMap(Data.init(base64URL:)),
              let lock = SecKeyCreateWithData(rsa(n, e) as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil),
              SecKeyVerifySignature(lock, .rsaSignatureMessagePKCS1v15SHA256, Data("\(parts[0]).\(parts[1])".utf8) as CFData, signature as CFData, nil) else { throw wrong }
        let claims = try JSONDecoder().decode(Claims.self, from: body)
        // A minute more, because clocks differ.
        guard claims.iss == "https://auth.openai.com", claims.aud.contains(client), claims.nonce == nonce, claims.exp > now.timeIntervalSince1970 - 60 else { throw wrong }
        return IDToken(sub: claims.sub, email: claims.email)
    }

    /// The two numbers of a public key in the form Apple's Security framework reads.
    static func rsa(_ n: Data, _ e: Data) -> Data {
        func piece(_ tag: UInt8, _ body: Data) -> Data {
            var length = Data()
            if body.count < 128 { length.append(UInt8(body.count)) } else {
                let bytes = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0.drop { $0 == 0 }) }
                length.append(0x80 | UInt8(bytes.count)); length.append(bytes)
            }
            return Data([tag]) + length + body
        }
        func number(_ value: Data) -> Data { piece(2, (value.first ?? 0) > 127 ? Data([0]) + value : value) }
        return piece(0x30, number(n) + number(e))
    }
}

// MARK: OpenRouter

enum OpenRouter {
    /// Lets the user allow the app on OpenRouter's page. What comes back is a normal key of their account.
    static func signIn() async throws -> String {
        let secret = SignIn.random(), path = "/\(SignIn.random())"
        let (answer, _) = try await SignIn.ask(path: path) { address in
            SignIn.page("https://openrouter.ai/auth", [("callback_url", address), ("code_challenge", SignIn.challenge(secret)), ("code_challenge_method", "S256"), ("key_label", "Plocal")])
        }
        guard let code = answer["code"] else { throw CancellationError() }
        struct Reply: Decodable { let key: String }
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/auth/keys")!, timeoutInterval: 60)
        request.httpMethod = "POST"
        return try JSONDecoder().decode(Reply.self, from: try await Account(.openrouter).send(request, json: ["code": code, "code_verifier": secret, "code_challenge_method": "S256"])).key
    }
}
