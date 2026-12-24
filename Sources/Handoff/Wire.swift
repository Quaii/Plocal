import Foundation
import Network

/// The Mac can't be reached right now. Anything else that goes wrong is a different error.
struct MacUnreachable: LocalizedError {
    var errorDescription: String? { tr("Your Mac can't be reached. Open Plocal on it and use the same network.") }
}

/// What the iPhone asks of the Mac.
enum HandoffRequest: Codable {
    case hello
    case transcribe(id: String, type: String, size: Int, languages: [String], speakers: Int?)
    case write(segments: [Segment], template: NoteTemplate, language: String)
    case answer(rules: String, prompt: String)
    /// A finished note for the library on the Mac.
    case keep(NoteCopy, size: Int)
}

enum HandoffReply: Codable {
    case hello(name: String)
    case needsAudio
    case progress(Double)
    case segments([Segment])
    case draft(NoteDraft)
    case text(String)
    case done
    case failed(String)
}

/// A note as it travels.
struct NoteCopy: Codable {
    struct Task: Codable { var title: String, done: Bool }
    var key, title: String
    var date: Date
    var duration: Double
    var type: String
    var source: String
    var folder, summary, templateID: String?
    var points: [String]
    var sections: [NoteSection]
    var segments: [Segment]
    var tasks: [Task]

    init(_ note: Recording) {
        key = note.key; title = note.title; date = note.date; duration = note.duration
        type = note.fileURL.pathExtension; source = note.sourceRaw; folder = note.folder
        summary = note.summary; templateID = note.templateID; points = note.points; sections = note.sections; segments = note.segments
        tasks = note.tasks.sorted { $0.order < $1.order }.map { Task(title: $0.title, done: $0.done) }
    }
}

/// Sends and receives whole messages over one connection. Each one is its length in four bytes, then its content.
final class Wire: @unchecked Sendable {
    private let connection: NWConnection
    private static let queue = DispatchQueue(label: "local.plaud.handoff")
    private static let limit = 64 << 20

    init(_ connection: NWConnection) { self.connection = connection }

    func open(timeout: Double) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            // Everything here runs on one queue, so this needs no lock.
            nonisolated(unsafe) var waiting: CheckedContinuation<Void, Error>? = done
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: waiting?.resume(); waiting = nil
                case .failed(let error): waiting?.resume(throwing: error); waiting = nil
                case .cancelled: waiting?.resume(throwing: CancellationError()); waiting = nil
                default: break // It may still be looking for the Mac.
                }
            }
            connection.start(queue: Self.queue)
            Self.queue.asyncAfter(deadline: .now() + timeout) { [connection] in if waiting != nil { connection.cancel() } }
        }
    }

    func close() { connection.cancel() }

    func send(_ data: Data) async throws {
        let length = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: length + data, completion: .contentProcessed { if let error = $0 { done.resume(throwing: error) } else { done.resume() } })
        }
    }

    func receive() async throws -> Data {
        let head = try await read(4)
        let length = head.reduce(0) { $0 << 8 | Int($1) }
        guard length <= Self.limit else { throw AppError(tr("The other side sent something too large.")) }
        return length == 0 ? Data() : try await read(length)
    }

    private func read(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { done in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let data, data.count == count { done.resume(returning: data) } else { done.resume(throwing: error ?? NWError.posix(.ECONNRESET)) }
            }
        }
    }

    func send(_ message: some Encodable) async throws { try await send(JSONEncoder().encode(message)) }
    func receive<T: Decodable>(_ type: T.Type) async throws -> T { try JSONDecoder().decode(type, from: try await receive()) }

    // MARK: Files

    func send(file: URL, progress: @MainActor (Double) -> Void = { _ in }) async throws {
        let size = Double(max(1, try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 1)), handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sent = 0
        while let part = try handle.read(upToCount: 512 << 10), !part.isEmpty {
            try await send(part)
            sent += part.count
            await progress(min(1, Double(sent) / size))
        }
    }

    func receive(file: URL, size: Int) async throws {
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var left = size
        while left > 0 {
            let part = try await receive()
            guard !part.isEmpty, part.count <= left else { throw AppError(tr("The recording arrived damaged.")) }
            try handle.write(contentsOf: part)
            left -= part.count
        }
    }
}
