import Foundation
import Observation

/// Settings and Keychain don't tell anybody when something in them changes. Everything that reads who does the work reads it through here,
/// so a screen that shows it is drawn again at once.
final class Choices: Observable, @unchecked Sendable {
    static let shared = Choices()
    private let registrar = ObservationRegistrar()
    private var all: Int { 0 }

    func read() { registrar.access(self, keyPath: \.all) }
    func changed() {
        guard Thread.isMainThread else { return DispatchQueue.main.async { self.changed() } }
        known = nil
        registrar.withMutation(of: self, keyPath: \.all) {}
    }

    private var known: Set<Service>?
    /// The providers the user has set up. Looking into the Keychain for each of them takes a moment, so it is only done after a change.
    @MainActor var connected: Set<Service> {
        read()
        if let known { return known }
        let found = Set(Service.allCases.filter { Account.saved($0)?.isUsable == true })
        known = found
        return found
    }

    // MARK: After the app was deleted

    /// iOS deletes the settings together with the app, but not the accounts in the Keychain. So who does the work is noted there, too.
    private static let place = "choices"
    private struct Kept: Codable { var place: Place; var service: Service? }

    static func keep() {
        let kept = Dictionary(uniqueKeysWithValues: [Work.speech, .writing].map { ($0.rawValue, Kept(place: $0.place, service: $0.service)) })
        guard let data = try? JSONEncoder().encode(kept), data != Keychain.load(place) else { return }
        do { try Keychain.save(data, as: place) } catch { PlaudLog.write("choices not kept: \(error.localizedDescription)") }
    }

    /// A choice that was made is always in the settings. If it is missing there but known here, the app was deleted in between.
    static func restore() {
        let kept = Keychain.load(place).flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) }
        for work in [Work.speech, .writing] where UserDefaults.standard.string(forKey: work.placeKey) == nil {
            guard let known = kept?[work.rawValue] else {
                // Before there was a note, only signing in with a plan tells: it always came with using the plan for writing.
                if work == .writing, let plan = [Service.chatgpt, .grok].first(where: { Account.saved($0)?.usesPlan == true && Account.saved($0)?.isUsable == true }) { work.use(plan) }
                continue
            }
            switch known.place {
            case .api: if let service = known.service, Account.saved(service)?.isUsable == true { work.use(service) }
            case .mac: if Keychain.load("mac") != nil { work.use(.mac) }
            case .device: break
            }
        }
        if kept == nil { keep() }
    }
}
