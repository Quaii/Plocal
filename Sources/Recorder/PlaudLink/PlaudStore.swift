import Foundation

/// What a Plaud sign-in gives us, kept in the Keychain of this iPhone only.
struct PlaudKeys: Codable {
    var token: String
    var host: String
    /// The account's number. The recorder is bound to it.
    var userID: String?
    var privatePEM: String?
    var publicPEM: String?
    /// Serial number to Plaud's signature for it.
    var signatures: [String: String] = [:]
    var lastSerial: String?

    static func load() -> PlaudKeys? { Keychain.load("plaud").flatMap { try? JSONDecoder().decode(PlaudKeys.self, from: $0) } }
    func save() throws { try Keychain.save(JSONEncoder().encode(self), as: "plaud") }
    static func remove() { Keychain.remove("plaud") }
}
