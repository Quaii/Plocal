import Foundation
import Network
import Testing
@testable import LocalPlaud

struct AskTests {
    @Test func saysHowLongItTook() async {
        await MainActor.run { #expect(StatusLine.length(4.9).filter(\.isNumber) == "4" && StatusLine.length(65).filter(\.isNumber) == "15" && StatusLine.length(-1).filter(\.isNumber) == "0") }
    }

    @Test func offersOnlyModelsThatWrite() {
        let ids = ["gpt-6.2-sol", "gpt-6.2-sol-2026-09-01", "o9-pro", "text-embedding-3-large", "gpt-image-2", "gpt-6-mini-tts", "whisper-1", "omni-moderation-latest", "gpt-6.2-codex", "olive-chat", "gpt-6.2-sol"]
        #expect(OfferedModel.writers(ids.map { OfferedModel(id: $0) }, from: .openai).map(\.id) == ["gpt-6.2-sol", "olive-chat"])
        #expect(OfferedModel.writers(["gemini-helium-pro", "imagen-4", "gemini-live"].map { OfferedModel(id: $0) }, from: .gemini).map(\.id) == ["gemini-helium-pro"])
    }

    @Test func findsModelsByName() {
        let list = [OfferedModel(id: "gpt-6.2-sol"), OfferedModel(id: "claude-opus-5-6", title: "Claude Opus 5.6")]
        #expect(OfferedModel.matching("opus 5.6", in: list).map(\.id) == ["claude-opus-5-6"])
        #expect(OfferedModel.matching(" ", in: list).count == 2 && OfferedModel.matching("llama", in: list).isEmpty)
    }

    @Test @MainActor func leavesRoomForTheKeyboard() {
        // Three models and the name of the provider, or five.
        #expect(ModelPanel.height(models: 20, groups: 2, isTyping: true) == 3 * 44 + 34 + 12 && ModelPanel.height(models: 20, groups: 2, isTyping: false) == 5 * 44 + 34 + 12)
        #expect(ModelPanel.height(models: 2, groups: 1, isTyping: true) == CGFloat(2 * 44 + 34 + 12))
    }

    @Test func readsEveryKindOfEvent() throws {
        func text(_ json: String) throws -> String? { Account.newText(try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])) }
        #expect(try text(#"{"choices":[{"delta":{"content":"Hi"}}]}"#) == "Hi")
        #expect(try text(#"{"choices":[{"delta":{"content":[{"type":"thinking","text":"hm"},{"type":"text","text":"Hi"}]}}]}"#) == "Hi")
        #expect(try text(#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}"#) == "Hi")
        #expect(try text(#"{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hm"}}"#) == nil)
        #expect(try text(#"{"choices":[]}"#) == nil)
    }

    /// Against a small server on this computer: an answer in pieces, one in one go, a refusal and a list of models.
    @Test func followsAnAnswerWhileItIsWritten() async throws {
        let server = try TinyServer(port: 18_094) { request in
            if request.hasPrefix("GET") { return (200, "application/json", #"{"data":[{"id":"old","created":1},{"id":"new","created":2},{"id":"tts-1","created":3}]}"#) }
            if request.contains("\"plain\"") { return (200, "application/json", #"{"choices":[{"message":{"content":"All at once"}}]}"#) }
            if request.contains("\"wrong\"") { return (401, "application/json", #"{"error":{"message":"Bad key"}}"#) }
            if request.contains("\"broken\"") { return (200, "text/event-stream", "data: {\"choices\":[{\"delta\":{\"content\":\"A\"}}]}\n\ndata: {\"error\":{\"message\":\"Overloaded\"}}\n\n") }
            return (200, "text/event-stream", "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"Fri\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"day\"}}]}\n\ndata: [DONE]\n\n")
        }
        defer { server.stop() }
        var account = Account(.custom)
        account.address = "http://127.0.0.1:18094/v1"
        @MainActor final class Seen { var parts: [String] = [] }
        let seen = await Seen()
        account.textModel = "pieces"
        #expect(try await account.answer(rules: "", prompt: "When?") { seen.parts.append($0) } == "Friday")
        #expect(await seen.parts == ["Fri", "Friday"])
        account.textModel = "plain"
        #expect(try await account.answer(rules: "", prompt: "When?") { _ in } == "All at once")
        for name in ["wrong", "broken"] {
            account.textModel = name
            let used = account
            await #expect(throws: ServiceRefusal.self) { try await used.answer(rules: "", prompt: "When?") { _ in } }
        }
        #expect(try await account.writers().map(\.id) == ["new", "old"])
    }
}

/// Answers every request with one fixed reply, then closes the line.
final class TinyServer: @unchecked Sendable {
    private let listener: NWListener
    init(port: UInt16, reply: @escaping @Sendable (String) -> (Int, String, String)) throws {
        listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { line in
            line.start(queue: .global())
            Self.read(line, Data(), reply)
        }
        listener.start(queue: .global())
    }
    func stop() { listener.cancel() }

    private static func read(_ line: NWConnection, _ sofar: Data, _ reply: @escaping @Sendable (String) -> (Int, String, String)) {
        line.receive(minimumIncompleteLength: 1, maximumLength: 100_000) { data, _, done, _ in
            let all = sofar + (data ?? Data()), text = String(decoding: all, as: UTF8.self)
            let parts = text.components(separatedBy: "\r\n\r\n")
            let length = text.lowercased().components(separatedBy: "content-length: ").dropFirst().first.flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
            guard parts.count > 1, parts.dropFirst().joined(separator: "\r\n\r\n").utf8.count >= length else { if !done { read(line, all, reply) }; return }
            let (code, type, body) = reply(text)
            line.send(content: Data("HTTP/1.1 \(code) X\r\nContent-Type: \(type)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8), completion: .contentProcessed { _ in line.cancel() })
        }
    }
}
