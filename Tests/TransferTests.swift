import CryptoKit
import Foundation
import Network
import SwiftData
import Testing
@testable import LocalPlaud

struct WiFiPacketTests {
    private let keys = SessionKeys(key: Data((0..<32).map { UInt8($0) }), nonce: Data((0..<12).map { UInt8($0) }), aad: Data("aad".utf8))

    @Test func packetHasTheRecordersLayout() throws {
        let raw = WiFiPacket(kind: 13, version: 3, fields: ["last": 1], body: Data([9, 8, 7])).encoded
        #expect(raw == Data([21, 0, 0, 3, 13, 0, 10, 0]) + Data(#"{"last":1}"#.utf8) + Data([9, 8, 7]))
        let back = try #require(WiFiPacket(raw))
        #expect(back.version == 3 && back.kind == 13 && back.number("last") == 1 && back.body == Data([9, 8, 7]))
        #expect(WiFiPacket(raw.dropLast()) == nil)
    }

    @Test func sealOpensOnceAndFollowsTheRecordersCipher() throws {
        var app = WiFiSeal(keys), recorder = WiFiSeal(keys)
        let first = try app.seal(Data("one".utf8)), second = try app.seal(Data("two".utf8))
        #expect(recorder.open(first) == Data("one".utf8))
        #expect(recorder.open(second) == Data("two".utf8))
        #expect(recorder.open(first) == nil)
        // The first number sent is 2.
        let box = try ChaChaPoly.SealedBox(nonce: ChaChaPoly.Nonce(data: keys.nonce), ciphertext: first.dropLast(16), tag: first.suffix(16))
        #expect(try ChaChaPoly.open(box, using: SymmetricKey(data: keys.key), authenticating: keys.aad).prefix(4) == Data([2, 0, 0, 0]))
        // A recorder that uses AES is answered with AES.
        let aes = try AES.GCM.seal(Data([0, 0, 0, 0]) + Data("hi".utf8), using: SymmetricKey(data: keys.key), nonce: AES.GCM.Nonce(data: keys.nonce), authenticating: keys.aad)
        #expect(app.open(aes.ciphertext + aes.tag) == Data("hi".utf8))
        #expect(app.usesAES)
    }
}

/// Plays the recorder's side over a real WebSocket on this machine.
@MainActor
private final class FakeWiFiRecorder {
    private let connection: NWConnection
    private var seal: WiFiSeal
    private let file: Data
    var token: String?
    var asked: [Int] = []
    /// Leaves out one part the first time, as a bad connection would.
    var skips = true

    init(keys: SessionKeys, port: UInt16, file: Data) {
        seal = WiFiSeal(keys)
        self.file = file
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        connection = NWConnection(to: .url(URL(string: "ws://127.0.0.1:\(port)")!), using: parameters)
        connection.start(queue: .main)
        send(WiFiPacket(kind: 2, version: 1, fields: ["token": "x", "pVer": 1]))
        receive()
    }

    private func send(_ packet: WiFiPacket) {
        guard let data = try? seal.seal(packet.encoded) else { return }
        connection.send(content: data, contentContext: .init(identifier: "m", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)]), completion: .idempotent)
    }

    private func receive() {
        connection.receiveMessage { data, _, _, error in
            Task { @MainActor in
                if let data, let plain = self.seal.open(data), let packet = WiFiPacket(plain) { self.answer(packet) }
                if error == nil { self.receive() }
            }
        }
    }

    private func answer(_ packet: WiFiPacket) {
        switch packet.kind {
        case 1: token = packet.fields["token"] as? String; send(WiFiPacket(kind: 1, version: 1, fields: ["status": 0]))
        case 12:
            let session = packet.number("session")!, start = packet.number("start")!, end = packet.number("end")!
            asked.append(start)
            send(WiFiPacket(kind: 12, version: 1, fields: ["session": session, "status": 0]))
            for offset in stride(from: start, to: end, by: 1_000) {
                if skips, offset == 3_000 { skips = false; continue }
                let part = file.subdata(in: offset..<min(offset + 1_000, end))
                send(WiFiPacket(kind: 13, version: 1, fields: ["session": session, "offset": offset, "length": part.count, "last": offset + part.count >= end ? 1 : 0], body: part))
            }
        default: break
        }
    }

    func hangUp() { connection.cancel() }
}

@MainActor @Suite(.serialized)
struct WiFiTransferTests {
    private let keys = SessionKeys(key: Data(repeating: 7, count: 32), nonce: Data(repeating: 1, count: 12), aad: Data())

    @Test func fetchesAFileAndAsksAgainForMissingParts() async throws {
        let file = Data((0..<9_500).map { UInt8($0 % 251) })
        let transfer = WiFiTransfer(keys: keys, token: "me", port: 18081)
        transfer.listen()
        try await Task.sleep(for: .milliseconds(300))
        let recorder = FakeWiFiRecorder(keys: keys, port: 18081, file: file)
        defer { transfer.stop(); recorder.hangUp() }
        try await transfer.waitUntilReady(seconds: 10)
        #expect(recorder.token == "me")
        var got = file.prefix(500)
        try await transfer.fetch(session: 5, from: 500, size: file.count) { got.append($0) }
        // Its parts start at 500, so none is left out this time.
        #expect(got == file)
        got = Data()
        try await transfer.fetch(session: 5, from: 0, size: file.count) { got.append($0) }
        #expect(got == file)
        #expect(recorder.asked == [500, 0, 3_000])
    }

    @Test func givesUpWhenStopped() async throws {
        let transfer = WiFiTransfer(keys: keys, token: "me", port: 18082)
        transfer.listen()
        Task { try? await Task.sleep(for: .milliseconds(200)); transfer.stop() }
        await #expect(throws: BLEError.self) { try await transfer.waitUntilReady(seconds: 10) }
    }
}

@MainActor @Suite(.serialized)
struct HandoffTests {
    private static var open: [ModelContainer] = []
    private let segments = [Segment(start: 0, end: 2, speaker: "Speaker 1", text: "Hello there")]

    private func start(_ pairing: Pairing, transcribed: @escaping (URL) -> Void = { _ in }, kept: @escaping (NoteCopy, Data?) -> Void = { _, _ in }) async throws -> MacServer {
        let segments = segments
        let server = MacServer(work: HandoffWork(
            name: "Desk Mac",
            transcribe: { file, _, _, progress in progress(.listening(0.5)); transcribed(file); return segments },
            write: { lines, template, language in NoteDraft(title: "\(lines.count) \(template.name) \(language)", summary: "S", points: [], tasks: []) },
            answer: { _, prompt in if prompt == "fail" { throw AppError("no model") }; return "answer to \(prompt)" },
            hasAudio: { _ in false },
            keep: { kept($0, $1.flatMap { try? Data(contentsOf: $0) }) }))
        server.start(pairing)
        for _ in 0..<300 where server.port == nil { try await Task.sleep(for: .milliseconds(10)) }
        return server
    }

    private func link(_ pairing: Pairing, _ server: MacServer) throws -> MacLink {
        let link = MacLink(paired: pairing)
        link.endpoint = .hostPort(host: "127.0.0.1", port: try #require(server.port))
        return link
    }

    @Test func sendsWorkToTheMacAndBack() async throws {
        let pairing = Pairing(code: Pairing.makeCode(), name: "Mac")
        var files: [Data] = [], kept: (NoteCopy, Data?)?
        let server = try await start(pairing, transcribed: { files.append((try? Data(contentsOf: $0)) ?? Data()) }, kept: { kept = ($0, $1) })
        defer { server.stop() }
        let link = try link(pairing, server)
        #expect(await link.isReachable())

        let key = "test-\(UUID().uuidString)", sound = Data((0..<1_400_000).map { UInt8($0 % 253) })
        let file = AudioFiles.folder.appending(path: "\(key).ogg")
        try sound.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try await link.transcribe(file) { _ in } == segments)
        #expect(files == [sound])
        // Asked again after a lost connection, the Mac still has the transcript.
        #expect(try await link.transcribe(file) { _ in } == segments)
        #expect(files.count == 1)
        #expect(try await link.write(segments, template: .general, language: "German").title == "1 General German")
        #expect(try await link.answer(rules: "", prompt: "x") == "answer to x")
        await #expect(throws: AppError.self) { try await link.answer(rules: "", prompt: "fail") }

        let container = try ModelContainer(for: Recording.self, TaskItem.self, Folder.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        Self.open.append(container)
        let note = Recording(key: key, title: "Budget", date: .now, duration: 3, fileName: "\(key).ogg", source: .recorder)
        note.sections = [NoteSection(title: "Decisions", items: ["Yes"])]
        container.mainContext.insert(note)
        try await link.keep(note)
        #expect(kept?.0.title == "Budget" && kept?.0.sections == note.sections && kept?.1 == sound)
    }

    @Test func refusesAnotherCode() async throws {
        let server = try await start(Pairing(code: Pairing.makeCode(), name: "Mac"))
        defer { server.stop() }
        let stranger = try link(Pairing(code: Pairing.makeCode(), name: "Mac"), server)
        await #expect(throws: MacUnreachable.self) { try await stranger.answer(rules: "", prompt: "x") }
    }

    @Test func readsTheCode() throws {
        let made = Pairing(code: Pairing.makeCode(), name: "Desk & Mac")
        #expect(Pairing(link: made.link) == made)
        #expect(Pairing.clean(Pairing.spaced(made.code).lowercased()) == made.code)
        #expect(Pairing.clean("too short") == nil)
        #expect(Pairing(link: try #require(URL(string: "localplaud://other?code=\(made.code)"))) == nil)
    }
}

struct TemplateTests {
    @Test @MainActor func keepsOnlyTheHeadingsThatWereAskedFor() throws {
        let template = NoteTemplate(name: "Visit", sections: ["Medicine", "Next visit"])
        let made = try NoteWriter.parse(#"{"summary":"S","sections":[{"title":"next visit","items":["- Monday"]},{"title":"Other","items":["x"]},{"title":"Medicine","items":[]}]}"#)
        #expect(NoteWriter.clean(made, template).sections == [NoteSection(title: "Next visit", items: ["Monday"])])
    }
}
