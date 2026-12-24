import Foundation
import Network
import Testing
@testable import LocalPlaud

/// Hands out a file slowly, and from any place in it, as the servers with the speech models do.
private final class SlowServer: @unchecked Sendable {
    static let size = 6_000_000
    private let listener: NWListener, queue = DispatchQueue(label: "slow")
    private var sent = 0, starts: [Int] = []
    static let content = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 / 1_000) })

    init(port: UInt16) throws {
        listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { [self] in $0.start(queue: queue); read($0, Data()) }
        listener.start(queue: queue)
    }
    var bytes: Int { queue.sync { sent } }
    var places: [Int] { queue.sync { starts } }
    func stop() { listener.cancel() }

    private func read(_ line: NWConnection, _ before: Data) {
        line.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, _, error in
            guard let data, error == nil else { return line.cancel() }
            let all = before + data
            guard let text = String(data: all, encoding: .utf8), text.contains("\r\n\r\n") else { return read(line, all) }
            let from = text.lowercased().firstMatch(of: /range: bytes=(\d+)-/).flatMap { Int($0.1) } ?? 0
            starts.append(from)
            var head = from > 0 ? "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(from)-\(Self.size - 1)/\(Self.size)\r\n" : "HTTP/1.1 200 OK\r\n"
            head += "Content-Length: \(Self.size - from)\r\nAccept-Ranges: bytes\r\nETag: \"one\"\r\nLast-Modified: Tue, 01 Dec 2026 10:00:00 GMT\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n"
            line.send(content: Data(head.utf8), completion: .contentProcessed { _ in self.send(line, from) })
        }
    }
    private func send(_ line: NWConnection, _ from: Int) {
        guard from < Self.size else { return line.send(content: nil, isComplete: true, completion: .idempotent) }
        let part = Self.content[from..<min(from + 40_000, Self.size)]
        line.send(content: part, completion: .contentProcessed { [self] error in
            guard error == nil else { return line.cancel() }
            sent += part.count
            queue.asyncAfter(deadline: .now() + 0.02) { self.send(line, from + part.count) }
        })
    }
}

@MainActor @Suite(.serialized) struct PauseTests {
    @Test func pausesAndGoesOnWhereItStopped() async throws {
        let model = SpeechModel.speakers, files = FileManager.default, aside = model.folder.appendingPathExtension("aside")
        if files.fileExists(atPath: model.folder.path) { try files.moveItem(at: model.folder, to: aside) }
        defer { try? files.removeItem(at: model.folder); if files.fileExists(atPath: aside.path) { try? files.moveItem(at: aside, to: model.folder) } }
        try files.createDirectory(at: model.folder, withIntermediateDirectories: true)
        let server = try SlowServer(port: 18_093)
        defer { server.stop() }
        let file = ModelFile(url: URL(string: "http://localhost:18093/one-\(UUID().uuidString)")!, path: "SpeechModels/speakers/one.bin", size: Int64(SlowServer.size))
        try JSONEncoder().encode([file]).write(to: model.folder.appending(path: "files.json"))

        let downloads = ModelDownloads.shared
        var part = 0.0, lowest = 1.0
        let job = Task { try await downloads.fetch(model) { part = $0; lowest = min(lowest, $0) } }
        func wait(_ seconds: Double, until done: () -> Bool) async throws { let end = Date.now + seconds; while !done(), .now < end { try await Task.sleep(for: .milliseconds(50)) } }

        try await wait(20) { part > 0.2 }
        #expect(part > 0.2)
        downloads.hold(true)
        try await Task.sleep(for: .seconds(1.5))
        let paused = server.bytes, shown = part
        try await Task.sleep(for: .seconds(2))
        #expect(server.bytes == paused, "Nothing may arrive while it is paused")
        #expect(part == shown)

        // A nervous finger
        lowest = 1
        downloads.hold(false); downloads.hold(true); downloads.hold(false)
        try await job.value
        #expect(try Data(contentsOf: file.place) == SlowServer.content)
        #expect(server.places.contains { $0 > 0 }, "It has to go on where it stopped: \(server.places)")
        #expect(lowest > shown - 0.15, "\(lowest) after \(shown)")
        #expect(!downloads.isHeld)
    }
}
