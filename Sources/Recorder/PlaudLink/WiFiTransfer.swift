import CryptoKit
import Foundation
import Network

/// The recorder's own Wi-Fi network.
struct RecorderNetwork: Equatable { var name: String, password: String }

/// The key of the Bluetooth session. The recorder uses the same one over Wi-Fi.
struct SessionKeys { let key, nonce, aad: Data }

/// One message over the recorder's Wi-Fi, little-endian:
/// [length u24][version u8][type u16][length of the JSON u16][JSON][data]
struct WiFiPacket {
    enum Kind { static let error = 0, handshake = 1, hello = 2, ping = 3, closing = 4, sync = 12, data = 13, stop = 15 }
    var version: UInt8 = 0
    var kind: Int
    var fields: [String: Any] = [:]
    var body = Data()

    init(kind: Int, version: UInt8 = 0, fields: [String: Any] = [:], body: Data = Data()) { self.kind = kind; self.version = version; self.fields = fields; self.body = body }

    init?(_ raw: Data) {
        let bytes = Data(raw)
        guard bytes.count >= 8 else { return nil }
        let length = Int(bytes[0]) | Int(bytes[1]) << 8 | Int(bytes[2]) << 16, json = Int(bytes[6]) | Int(bytes[7]) << 8
        guard length <= bytes.count, 8 + json <= length else { return nil }
        version = bytes[3]
        kind = Int(bytes[4]) | Int(bytes[5]) << 8
        if json > 0 { fields = (try? JSONSerialization.jsonObject(with: bytes.subdata(in: 8..<8 + json))) as? [String: Any] ?? [:] }
        body = bytes.subdata(in: 8 + json..<length)
    }

    var encoded: Data {
        let json = fields.isEmpty ? Data() : (try? JSONSerialization.data(withJSONObject: fields)) ?? Data()
        let length = 8 + json.count + body.count
        return Data([UInt8(length & 255), UInt8(length >> 8 & 255), UInt8(length >> 16 & 255), version, UInt8(kind & 255), UInt8(kind >> 8 & 255), UInt8(json.count & 255), UInt8(json.count >> 8 & 255)]) + json + body
    }

    func number(_ name: String) -> Int? { (fields[name] as? NSNumber)?.intValue }
}

/// Seals and opens messages. The counters start again with every connection.
struct WiFiSeal {
    let keys: SessionKeys
    private var sent: UInt32 = 1
    private var seen: Int64 = -1
    /// Some firmware uses AES instead of ChaCha20. The recorder speaks first, so its first message settles it.
    private(set) var usesAES = false

    init(_ keys: SessionKeys) { self.keys = keys }

    mutating func seal(_ packet: Data) throws -> Data {
        sent += 1
        let plain = Data(Proto.u32le(sent)) + packet, key = SymmetricKey(data: keys.key)
        if usesAES {
            let box = try AES.GCM.seal(plain, using: key, nonce: AES.GCM.Nonce(data: keys.nonce), authenticating: keys.aad)
            return box.ciphertext + box.tag
        }
        let box = try ChaChaPoly.seal(plain, using: key, nonce: ChaChaPoly.Nonce(data: keys.nonce), authenticating: keys.aad)
        return box.ciphertext + box.tag
    }

    /// Nil when the message is not from this session or was seen before.
    mutating func open(_ data: Data) -> Data? {
        guard data.count >= 20 else { return nil }
        let text = data.dropLast(16), tag = data.suffix(16), key = SymmetricKey(data: keys.key)
        func chacha() -> Data? { (try? ChaChaPoly.SealedBox(nonce: ChaChaPoly.Nonce(data: keys.nonce), ciphertext: text, tag: tag)).flatMap { try? ChaChaPoly.open($0, using: key, authenticating: keys.aad) } }
        func aes() -> Data? { (try? AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: keys.nonce), ciphertext: text, tag: tag)).flatMap { try? AES.GCM.open($0, using: key, authenticating: keys.aad) } }
        var plain = usesAES ? aes() : chacha()
        if plain == nil { plain = usesAES ? chacha() : aes(); if plain != nil { usesAES.toggle() } }
        guard let plain = plain.map({ Data($0) }) else { return nil }
        let number = Int64(plain[0]) | Int64(plain[1]) << 8 | Int64(plain[2]) << 16 | Int64(plain[3]) << 24
        guard number > seen else { return nil }
        seen = number
        return plain.subdata(in: 4..<plain.count)
    }
}

/// Copies recordings over the recorder's own Wi-Fi. The iPhone joins that network and waits, and the recorder calls it.
@MainActor
final class WiFiTransfer {
    private let keys: SessionKeys, token: String, port: NWEndpoint.Port
    private var listener: NWListener?
    private var connection: NWConnection?
    private var seal: WiFiSeal
    private var version: UInt8 = 0
    private(set) var isReady = false
    private var stopped = false
    private var pull: AsyncThrowingStream<WiFiPacket, Error>.Continuation?
    private var lastNews = Date.now

    init(keys: SessionKeys, token: String, port: NWEndpoint.Port = 8081) {
        self.keys = keys; self.token = token; self.port = port
        seal = WiFiSeal(keys)
    }

    // MARK: Waiting for the recorder

    /// Also called when the app comes back, because iOS may have closed the port in the meantime.
    func listen() {
        guard !stopped, connection == nil else { return }
        listener?.cancel()
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.setClientRequestHandler(.main) { protocols, _ in NWProtocolWebSocket.Response(status: .accept, subprotocol: protocols.first) }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        do {
            let made = try NWListener(using: parameters, on: port)
            made.stateUpdateHandler = { PlaudLog.write("wifi: listener \($0)") }
            made.newConnectionHandler = { [weak self] new in Task { @MainActor in self?.accept(new) } }
            made.start(queue: .main)
            listener = made
        } catch { PlaudLog.write("wifi: can't listen: \(error)") }
    }

    private func accept(_ new: NWConnection) {
        PlaudLog.write("wifi: the recorder is calling")
        connection?.cancel()
        connection = new
        isReady = false
        seal = WiFiSeal(keys)
        new.stateUpdateHandler = { [weak self, weak new] state in
            Task { @MainActor in
                guard let self, let new, new === self.connection else { return }
                switch state { case .failed, .cancelled: self.dropped("\(state)"); default: break }
            }
        }
        new.start(queue: .main)
        receive(from: new)
    }

    private func receive(from source: NWConnection) {
        source.receiveMessage { [weak self, weak source] data, context, _, error in
            Task { @MainActor in
                guard let self, let source, source === self.connection else { return }
                let kind = (context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata)?.opcode
                if let data, !data.isEmpty, kind == .binary { self.arrived(data) }
                if error != nil || kind == .close || context == nil { return self.dropped(error.map { "\($0)" } ?? "closed") }
                self.receive(from: source)
            }
        }
    }

    private func dropped(_ why: String) {
        PlaudLog.write("wifi: connection lost: \(why)")
        connection?.cancel(); connection = nil
        isReady = false
        pull?.finish(throwing: BLEError.message(tr("The Wi-Fi connection to the recorder was lost.")))
        listen()
    }

    /// Returns once the recorder has called and accepted us.
    func waitUntilReady(seconds: Double) async throws {
        let end = Date.now.addingTimeInterval(seconds)
        while !isReady {
            if stopped { throw BLEError.cancelled }
            guard Date.now < end else { throw RecorderError.message(tr("The recorder didn't answer over Wi-Fi. Check that the iPhone is on the recorder's network.")) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func stop() {
        stopped = true; isReady = false
        pull?.finish(throwing: BLEError.cancelled)
        connection?.cancel(); connection = nil
        listener?.cancel(); listener = nil
    }

    // MARK: Messages

    private func send(_ kind: Int, _ fields: [String: Any] = [:]) {
        guard let connection, let data = try? seal.seal(WiFiPacket(kind: kind, version: version, fields: fields).encoded) else { return }
        connection.send(content: data, contentContext: .init(identifier: "message", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)]), completion: .contentProcessed { if let error = $0 { PlaudLog.write("wifi: send failed: \(error)") } })
    }

    private func arrived(_ data: Data) {
        guard let plain = seal.open(data), let packet = WiFiPacket(plain) else { return PlaudLog.write("wifi: unreadable message, \(data.count) bytes") }
        version = packet.version
        lastNews = .now
        if packet.kind != WiFiPacket.Kind.data { PlaudLog.write("wifi: message \(packet.kind), status \(packet.number("status").map(String.init) ?? "-")") }
        switch packet.kind {
        case WiFiPacket.Kind.hello: send(WiFiPacket.Kind.handshake, ["token": token, "stamp": Int(Date.now.timeIntervalSince1970)])
        case WiFiPacket.Kind.handshake: isReady = packet.number("status") ?? 0 == 0
        case WiFiPacket.Kind.ping: send(WiFiPacket.Kind.ping)
        case WiFiPacket.Kind.closing: dropped("the recorder switched its Wi-Fi off")
        default: pull?.yield(packet)
        }
    }

    // MARK: Copying

    /// Fetches a recording from `start` to its end.
    func fetch(session: UInt32, from start: Int, size: Int, onChunk: (Data) -> Void) async throws {
        var position = start, tries = 0
        while position < size {
            let before = position
            do { try await run(session: session, from: &position, size: size, onChunk: onChunk) }
            catch BLEError.timeout(let why) where isReady && tries < 3 { PlaudLog.write("wifi: \(why) at \(position)") }
            tries = position > before ? 0 : tries + 1
            guard position >= size || tries < 3 else { throw BLEError.message(tr("The recording didn't arrive completely over Wi-Fi.")) }
            if position < size { send(WiFiPacket.Kind.stop, ["session": Int(session), "scene": 0]) }
        }
    }

    /// One request. Ends early when a part is missing, so the caller asks again from there.
    private func run(session: UInt32, from position: inout Int, size: Int, onChunk: (Data) -> Void) async throws {
        guard isReady else { throw BLEError.message(tr("The Wi-Fi connection to the recorder was lost.")) }
        let (packets, source) = AsyncThrowingStream.makeStream(of: WiFiPacket.self)
        pull = source
        lastNews = .now
        let watch = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(1))
                if Date.now.timeIntervalSince(lastNews) > 10 { source.finish(throwing: BLEError.timeout("nothing arrived for 10 seconds")) }
            }
        }
        defer { watch.cancel(); pull = nil }
        send(WiFiPacket.Kind.sync, ["session": Int(session), "scene": 0, "start": position, "end": size])
        // Until the recorder answers, parts of the request before this one may still arrive.
        var answered = false
        for try await packet in packets {
            guard packet.number("session").map({ $0 == Int(session) }) ?? true else { continue }
            if packet.kind == WiFiPacket.Kind.sync || packet.kind == WiFiPacket.Kind.error {
                if let status = packet.number("status"), status != 0 { throw BLEError.message(tr("The recorder refused the copy over Wi-Fi (status \(status)).")) }
                if packet.kind == WiFiPacket.Kind.sync { answered = true }
                continue
            }
            guard packet.kind == WiFiPacket.Kind.data, let offset = packet.number("offset") else { continue }
            if offset > position { if answered { return } else { continue } }
            answered = answered || offset == position
            if offset == position, !packet.body.isEmpty { onChunk(packet.body); position += packet.body.count }
            if packet.number("last") == 1 || position >= size { return }
        }
    }
}
