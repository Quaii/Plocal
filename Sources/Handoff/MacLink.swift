import Foundation
import Network
import Observation
import SwiftData

/// The iPhone's side: sends work to the paired Mac.
@MainActor @Observable
final class MacLink {
    static let shared = MacLink()

    private(set) var paired: Pairing?
    /// Also puts finished notes into the library on the Mac.
    var keepsNotes: Bool { didSet { UserDefaults.standard.set(keepsNotes, forKey: "keepsNotesOnMac") } }
    /// A pairing link that was opened and still needs the user's yes.
    var offered: Pairing?
    /// Set by tests, which don't look for the Mac on the network.
    @ObservationIgnored var endpoint: NWEndpoint?
    @ObservationIgnored private var sending = false

    init(paired: Pairing? = nil) {
        self.paired = paired ?? Keychain.load("mac").flatMap { try? JSONDecoder().decode(Pairing.self, from: $0) }
        keepsNotes = UserDefaults.standard.object(forKey: "keepsNotesOnMac") as? Bool ?? true
    }

    /// Checks that the Mac answers before anything is saved.
    func pair(_ new: Pairing) async throws {
        var new = new
        guard case .hello(let name) = try await ask(.hello, of: new) else { throw AppError(tr("The Mac gave an answer the app doesn't know.")) }
        new.name = name
        try Keychain.save(JSONEncoder().encode(new), as: "mac")
        paired = new
    }

    func forget() {
        Keychain.remove("mac")
        paired = nil
        for work in [Work.speech, .writing] where work.place == .mac { work.use(.device) }
    }

    func isReachable() async -> Bool { guard let paired else { return false }; return (try? await ask(.hello, of: paired)) != nil }

    // MARK: Work

    func transcribe(_ file: URL, speakers: Int? = nil, progress: @escaping Transcriber.Progress) async throws -> [Segment] {
        let id = file.deletingPathExtension().lastPathComponent, size = try Self.size(of: file)
        progress(.sending(0))
        guard case .segments(let made) = try await ask(.transcribe(id: id, type: file.pathExtension, size: size, languages: SpokenLanguages.chosen, speakers: speakers), file: file, progress: progress) else { throw Self.confused }
        return made
    }

    func write(_ segments: [Segment], template: NoteTemplate, language: String) async throws -> NoteDraft {
        guard case .draft(let made) = try await ask(.write(segments: segments, template: template, language: language)) else { throw Self.confused }
        return made
    }

    func answer(rules: String, prompt: String) async throws -> String {
        guard case .text(let made) = try await ask(.answer(rules: rules, prompt: prompt)) else { throw Self.confused }
        return made
    }

    func keep(_ note: Recording) async throws {
        guard case .done = try await ask(.keep(NoteCopy(note), size: try Self.size(of: note.fileURL)), file: note.fileURL) else { throw Self.confused }
    }

    private static var confused: AppError { AppError(tr("The Mac gave an answer the app doesn't know. Use the same version on both.")) }
    private static func size(of file: URL) throws -> Int { try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0 }

    // MARK: Copies for the Mac's library

    private static var waiting: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "waitingForMac") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "waitingForMac") }
    }

    /// Notes wait here until the Mac is in reach.
    func send(_ note: Recording) {
        guard paired != nil, keepsNotes, !note.isSample else { return }
        Self.waiting.insert(note.key)
        if let library = note.modelContext { Task { await sendWaiting(library) } }
    }

    func sendWaiting(_ library: ModelContext) async {
        guard paired != nil, keepsNotes, !sending, !Self.waiting.isEmpty else { return }
        sending = true
        defer { sending = false }
        for key in Self.waiting {
            guard let note = try? library.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.key == key })).first else { Self.waiting.remove(key); continue }
            do { try await keep(note); Self.waiting.remove(key) } catch { PlaudLog.write("note not sent to the Mac: \(error)"); if error is MacUnreachable { return } }
        }
    }

    // MARK: One question, one answer

    private func ask(_ request: HandoffRequest, of mac: Pairing? = nil, file: URL? = nil, progress: Transcriber.Progress = { _ in }) async throws -> HandoffReply {
        guard let mac = mac ?? paired else { throw AppError(tr("Connect your Mac in Settings first.")) }
        let wire = Wire(NWConnection(to: endpoint ?? .service(name: mac.serviceName, type: Pairing.serviceType, domain: "local.", interface: nil), using: mac.parameters))
        defer { wire.close() }
        do {
            try await wire.open(timeout: 8)
            try await wire.send(request)
            while true {
                switch try await wire.receive(HandoffReply.self) {
                case .needsAudio: if let file { try await wire.send(file: file) { part in progress(.sending(part)) }; progress(.listening(nil)) } else { throw Self.confused }
                case .progress(let part): progress(.listening(part))
                case .failed(let why): throw AppError(tr("Your Mac says: \(why)"))
                case let answer: return answer
                }
            }
        } catch let error as AppError { throw error } catch let error as CocoaError { throw error } catch let error as DecodingError { PlaudLog.write("handoff: \(error)"); throw Self.confused } catch {
            PlaudLog.write("mac not reached: \(error)")
            throw MacUnreachable()
        }
    }
}
