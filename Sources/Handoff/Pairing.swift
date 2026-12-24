import CryptoKit
import Foundation
import Network

/// The secret an iPhone and a Mac share. The Mac makes it and shows it as a QR code.
struct Pairing: Codable, Equatable, Identifiable {
    var id: String { code }
    /// 16 letters and digits, about 80 bits. Letters that look alike are left out.
    var code: String
    var name: String

    private static let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    static func makeCode() -> String { String((0..<16).map { _ in letters.randomElement()! }) }

    /// Accepts the code with or without dashes.
    static func clean(_ text: String) -> String? {
        let code = text.uppercased().filter { letters.contains($0) }
        return code.count == 16 ? code : nil
    }

    static func spaced(_ code: String) -> String {
        stride(from: 0, to: code.count, by: 4).map { String(code.dropFirst($0).prefix(4)) }.joined(separator: "-")
    }

    // MARK: The link in the QR code

    var link: URL {
        var parts = URLComponents()
        parts.scheme = "localplaud"
        parts.host = "pair"
        parts.queryItems = [URLQueryItem(name: "code", value: code), URLQueryItem(name: "name", value: name)]
        return parts.url!
    }

    init(code: String, name: String) { self.code = code; self.name = name }

    init?(link: URL) {
        guard link.scheme == "localplaud", link.host() == "pair", let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
              let code = items.first(where: { $0.name == "code" })?.value.flatMap(Self.clean) else { return nil }
        self.init(code: code, name: String((items.first { $0.name == "name" }?.value ?? "Mac").prefix(60)))
    }

    // MARK: The connection

    static let serviceType = "_localplaud._tcp"

    private func derive(_ purpose: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data("LocalPlaud \(purpose)".utf8), using: SymmetricKey(data: Data(code.utf8))))
    }

    /// How the Mac is found on the network. It says nothing about the code.
    var serviceName: String { "LocalPlaud " + derive("name").prefix(6).map { String(format: "%02x", $0) }.joined() }

    /// Encrypted, and only possible for somebody who has the code.
    var parameters: NWParameters {
        let tls = NWProtocolTLS.Options()
        func dispatch(_ data: Data) -> __DispatchData { data.withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, dispatch(derive("key")), dispatch(Data("LocalPlaud".utf8)))
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_256_GCM_SHA384))!)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        // Notices within half a minute when the other side has gone to sleep.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10; tcp.keepaliveInterval = 5; tcp.keepaliveCount = 4
        let made = NWParameters(tls: tls, tcp: tcp)
        made.includePeerToPeer = true
        return made
    }
}
