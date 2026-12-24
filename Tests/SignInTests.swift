import Foundation
import Security
import SwiftUI
import Testing
@testable import LocalPlaud

struct SignInTests {
    @Test func provesWhoAsked() {
        // The example from the standard, RFC 7636.
        #expect(SignIn.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(SignIn.random() != SignIn.random() && SignIn.random().count == 43)
    }

    @Test func asksChatGPTTheWayOpenAIWants() throws {
        func values(_ known: ChatGPT.Session?) throws -> [String: String] {
            let page = SignIn.page("https://auth.openai.com/api/accounts/authorize", ChatGPT.question(known: known, host: "urn:uuid:1", address: "http://127.0.0.1:5/auth/callback", state: "s", nonce: "n", challenge: "c"))
            return try #require(AnswerDoor.values("GET \(page.path())?\(page.query() ?? "") HTTP/1.1", path: "/api/accounts/authorize"))
        }
        let new = try values(nil)
        #expect(new["client_id"] == "dynamic_agent_client" && new["agent_name_hint"] == "Plocal" && new["id_token_hint"] == nil)
        #expect(new["redirect_uri"] == "http://127.0.0.1:5/auth/callback" && new["scope"]?.contains("chatgpt.tokens.use.direct") == true && new["resource"] == "https://api.openai.com/v1")
        let again = try values(.init(client: "oaiapp_1", subject: "me", email: "a+b@c.d", tokens: .init(access: "a", refresh: "r", id: "i", end: .now)))
        #expect(again["client_id"] == "oaiapp_1" && again["agent_name_hint"] == nil && again["id_token_hint"] == "i" && again["login_hint"] == "a+b@c.d")
    }

    @Test func takesOnlyTheRightAnswer() throws {
        let good = try ChatGPT.read(["state": "s", "code": "c", "client_id": "oaiapp_1"], state: "s", known: nil)
        #expect(good.code == "c" && good.client == "oaiapp_1")
        #expect(try ChatGPT.read(["state": "s", "code": "c"], state: "s", known: "oaiapp_1").client == "oaiapp_1")
        for (answer, known) in [(["state": "x", "code": "c", "client_id": "oaiapp_1"], nil), (["state": "s", "code": "c"], nil), (["state": "s", "client_id": "oaiapp_1"], nil),
                                (["state": "s", "code": "c", "client_id": "dynamic_agent_client"], nil), (["state": "s", "code": "c", "client_id": "oaiapp_2"], "oaiapp_1")] as [([String: String], String?)] {
            #expect(throws: AppError.self) { try ChatGPT.read(answer, state: "s", known: known) }
        }
        // Whoever says no hasn't made a mistake.
        #expect(throws: CancellationError.self) { try ChatGPT.read(["state": "s", "error": "access_denied"], state: "s", known: nil) }
    }

    @Test func hearsOneAnswerOnThisDevice() async throws {
        let door = AnswerDoor(path: "/auth/callback")
        let port = try await door.open()
        defer { door.close() }
        func ask(_ path: String) async throws -> Int? { (try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)\(path)")!).1 as? HTTPURLResponse)?.statusCode }
        #expect(try await ask("/favicon.ico") == 404)
        #expect(try await ask("/auth/callback?code=a%2Bb&scope=one+two") == 200)
        #expect(try await door.answer() == ["code": "a+b", "scope": "one two"])
    }

    @Test func tellsWhenThePageIsClosed() async throws {
        let door = AnswerDoor(path: "/")
        _ = try await door.open()
        door.close()
        await #expect(throws: CancellationError.self) { try await door.answer() }
    }

    @Test func checksTheSignature() throws {
        let key = try #require(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2_048] as CFDictionary, nil))
        let open = try #require(SecKeyCopyPublicKey(key).flatMap { SecKeyCopyExternalRepresentation($0, nil) }) as Data
        let n = open.subdata(in: 9..<265), e = open.suffix(3)
        #expect(IDToken.rsa(n, Data(e)) == open)
        let list = Data(#"{"keys":[{"kty":"EC","kid":"x"},{"kty":"RSA","kid":"k","n":"\#(n.base64URL)","e":"\#(Data(e).base64URL)"}]}"#.utf8)
        func token(_ audience: String = #""oaiapp_1""#, issuer: String = "https://auth.openai.com", nonce: String = "n", end: Double = 2_000) throws -> String {
            let text = Data(#"{"alg":"RS256","kid":"k"}"#.utf8).base64URL + "." + Data(#"{"iss":"\#(issuer)","sub":"me","aud":\#(audience),"exp":\#(end),"nonce":"\#(nonce)","email":"a@b.c"}"#.utf8).base64URL
            return text + "." + (try #require(SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(text.utf8) as CFData, nil)) as Data).base64URL
        }
        func read(_ token: String) throws -> IDToken { try IDToken.read(token, keys: list, client: "oaiapp_1", nonce: "n", now: Date(timeIntervalSince1970: 1_000)) }
        #expect(try read(token()).email == "a@b.c")
        #expect(try read(token(#"["other","oaiapp_1"]"#)).sub == "me")
        for wrong in [try token(#""other""#), try token(issuer: "https://evil.example"), try token(nonce: "x"), try token(end: 900)] { #expect(throws: AppError.self) { try read(wrong) } }
        var parts = try token().split(separator: ".").map(String.init)
        parts[1] = Data(#"{"iss":"https://auth.openai.com","sub":"you","aud":"oaiapp_1","exp":2000,"nonce":"n"}"#.utf8).base64URL
        #expect(throws: AppError.self) { try read(parts.joined(separator: ".")) }
    }

    @Test func readsAnAnswerFromThePlan() throws {
        func event(_ text: String) throws -> Account.PlanEvent { try Account.planEvent(Data(text.utf8)) }
        #expect(try event(#"{"type":"response.output_text.delta","delta":"Hi"}"#) == .words("Hi"))
        #expect(try event(#"{"type":"response.reasoning_summary_text.delta","delta":"Hm"}"#) == .other)
        #expect(try event(#"{"type":"response.completed","response":{}}"#) == .end)
        #expect(try event("[DONE]") == .other)
        let limit = #"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded","message":"No"}}}"#
        #expect { try event(limit) } throws: { ($0 as? ServiceRefusal)?.marker == "subscription_sharing_usage_limit_exceeded" }
        #expect(ServiceRefusal.marker(Data(#"{"error":"invalid_grant"}"#.utf8)) == "invalid_grant")
        let list = #"{"models":[{"slug":"gpt-6.2-sol","display_name":"GPT","visibility":"list"},{"slug":"x","visibility":"hide"}]}"#
        #expect(try Account.planModels(Data(list.utf8)) == [OfferedModel(id: "gpt-6.2-sol", title: "GPT")])
    }

    @Test func readsGroksWords() throws {
        let text = #"{"text":"Hi you","duration":2,"words":[{"text":"Hi","start":0.2,"end":0.4,"speaker":1},{"text":"you","start":0.5,"end":0.9}]}"#
        #expect(try Account.grokWords(Data(text.utf8)) == [.init(text: "Hi", start: 0.2, end: 0.4, speaker: "1"), .init(text: "you", start: 0.5, end: 0.9)])
    }

    @Test func readsWordsInTheirOwnDirection() {
        #expect("12: مرحبا iPhone".readingDirection == .rightToLeft)
        #expect("“Hello” مرحبا".readingDirection == .leftToRight)
        #expect("12:30".readingDirection == nil)
    }

    @Test func readsGroksSignIn() throws {
        func code(_ page: String) throws -> GrokPlan.Code { try JSONDecoder().decode(GrokPlan.Code.self, from: Data(#"{"device_code":"d","user_code":"AB-CD","verification_uri":"https://accounts.x.ai/oauth2/device","verification_uri_complete":"\#(page)","expires_in":1800,"interval":5}"#.utf8)) }
        #expect(try GrokPlan.page(code("https://accounts.x.ai/oauth2/device?user_code=AB-CD"))?.query() == "user_code=AB-CD")
        for wrong in ["https://evil.example/x.ai", "http://accounts.x.ai/", "https://accountsx.ai/"] { #expect(try GrokPlan.page(code(wrong)) == nil) }
        #expect(["authorization_pending", "slow_down", "access_denied", "expired_token", ""].map(GrokPlan.turn) == [.wait, .slower, .refused, .over, .over])
        #expect(GrokPlan.email("a.\(Data(#"{"email":"a@b.c"}"#.utf8).base64URL).c") == "a@b.c" && GrokPlan.email("x") == nil)
    }

    @Test func saysItsOwnNameToXAI() throws {
        var account = Account(.grok)
        account.key = "k"
        #expect(try account.request("responses").value(forHTTPHeaderField: "x-grok-client-identifier") == nil)
        account.address = GrokPlan.textAddress
        let request = try account.request("responses")
        #expect(request.url?.absoluteString == "https://cli-chat-proxy.grok.com/v1/responses" && request.value(forHTTPHeaderField: "x-grok-client-identifier") == "plocal")
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Plocal/1.0.") == true && request.value(forHTTPHeaderField: "Authorization") == "Bearer k")
    }

    @Test func readsWhatClaudeCodePrints() {
        #expect(ClaudeCode.event(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}}"#) == .words("Hi"))
        #expect(ClaudeCode.event(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"Hm"}}}"#) == .other)
        #expect(ClaudeCode.event(#"{"type":"system","subtype":"init"}"#) == .other && ClaudeCode.event("oops") == .other)
        #expect(ClaudeCode.event(#"{"type":"result","subtype":"success","is_error":false,"result":"Hi you"}"#) == .end("Hi you"))
        #expect(ClaudeCode.event(#"{"type":"result","subtype":"success","is_error":true,"result":"No"}"#) == .failed("No", isSignIn: false))
        #expect(ClaudeCode.event(#"{"type":"assistant","error":"authentication_failed"}"#) == .failed("", isSignIn: true))
        let all = ClaudeCode.arguments(rules: "r", model: "opus")
        #expect(all[all.firstIndex(of: "--tools")! + 1] == "" && all.contains("--no-session-persistence") && !all.contains("--bare"))
    }
}
