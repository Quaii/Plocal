import Foundation
import Security

/// A real Plaud recorder over Bluetooth. Plaud's servers are only needed the first time, to fetch the recorder's key.
@MainActor
final class PlaudConnection: RecorderConnection {
    var events = RecorderEvents()
    private var keys = PlaudKeys.load()
    private var privateKey: SecKey?
    /// Picked or typed by the user, for when the recorder can't show its serial number.
    private var chosenSerial: String?
    /// Whether the only recorder set up before was tried already. If it was a different one, the next try asks.
    private var hasGuessed = false
    private var wifi: WiFiTransfer?
    private var stopping = false
    /// Created on first use, because creating it asks for Bluetooth permission.
    private lazy var link: BLEManager = {
        let link = BLEManager()
        link.onLog = { [weak self] in self?.events.status($0) }
        link.onLinkLost = { [weak self] in self?.events.lost() }
        link.onTakenOver = { [weak self] in self?.events.takenOver() }
        link.onNearby = { [weak self] in self?.events.nearby() }
        link.onEvent = { [weak self] event in
            guard let events = self?.events else { return }
            switch event {
            case .newFile: events.newRecording()
            case .recordingStarted(let session): events.recording(.started(Date(timeIntervalSince1970: Double(session))))
            case .recordingPaused: events.recording(.paused)
            case .recordingResumed: events.recording(.resumed)
            case .recordingStopped: events.recording(.stopped)
            case .recordingDuration(_, let milliseconds): events.recording(.running(Double(milliseconds) / 1_000))
            case .bookmark(let session): events.recording(.marked(Date(timeIntervalSince1970: Double(session))))
            case .other: break
            }
        }
        return link
    }()

    var isSignedIn: Bool { !(keys?.token ?? "").isEmpty || isPaired }
    var isPaired: Bool { keys?.lastSerial.map { keys?.signatures[$0] != nil } ?? false }
    var isOpen: Bool { Recorder.mayUseBluetooth && link.isConnected }

    func signIn(token: String) throws {
        let user = PlaudAPI.subject(of: token)
        // Keys belong to an account, so another account starts from nothing.
        var new = keys?.userID == user && user != nil ? keys! : PlaudKeys(token: token, host: PlaudAPI.hostFromToken(token), userID: user)
        new.token = token
        try new.save()
        keys = new
        privateKey = nil
    }

    func signOut() {
        waitForRecorder(false)
        link.disconnect()
        PlaudKeys.remove()
        PlaudSignIn.forget()
        keys = nil; privateKey = nil
    }

    func close() { link.disconnect() }
    func waitForRecorder(_ waiting: Bool) { if waiting || isPaired, Recorder.mayUseBluetooth { link.waitsForKnown = waiting } }

    // MARK: Connecting

    /// Connects and unlocks. Bluetooth fails for passing reasons, so it tries three times.
    func open() async throws {
        if link.isConnected { return }
        for attempt in 1...3 {
            do { return try await openOnce() } catch {
                link.disconnect()
                PlaudLog.write("attempt \(attempt) failed: \(error)")
                if case BLEError.notFound = error { throw RecorderError.notFound }
                if link.sharesLink, attempt == 3, case BLEError.timeout = error {
                    throw RecorderError.message(tr("The recorder doesn't answer, because the Plaud app is still connected to it. Close the Plaud app, or turn Bluetooth off for it in the Settings app. Then connect again."))
                }
                guard attempt < 3, (error as? BLEError)?.isRetryable ?? false else { throw error }
                try await Task.sleep(for: .seconds(attempt * 2))
            }
        }
    }

    private func openOnce() async throws {
        let (key, publicPEM) = try await accountKey()
        try await link.connect(knownSerials: Set(keys?.signatures.keys.map { $0 } ?? []))
        let serial = try await serial()
        let signature = try await signature(for: serial)
        try await link.unlockProtocol20(signatureBase64: signature, privateKey: key, publicKeyPEM: publicPEM)
        try await link.handshake(token: keys?.userID ?? serial)
        keys?.lastSerial = serial
        chosenSerial = nil
        hasGuessed = false
        try keys?.save()
        // Recordings are named after the recorder's clock. The original app also sets it each time.
        try? await link.syncClock()
    }

    /// A recorder shows its serial number only while nothing is connected to it. When iOS already holds a link to it,
    /// the number comes from the list of recorders in the Plaud account, or else from the user.
    private func serial() async throws -> String {
        if let shown = link.discoveredSerial { return shown }
        if link.isKnownPeripheral, let known = keys?.lastSerial { return known }
        if let chosenSerial { return chosenSerial }
        events.status(tr("Looking up your recorder"))
        var mine: [AccountRecorder] = []
        if let keys, !keys.token.isEmpty {
            do { mine = try await PlaudAPI(userToken: keys.token, host: keys.host).devices() } catch { PlaudLog.write("device list failed: \(error)") }
        }
        let sameName = mine.filter { !$0.name.isEmpty && $0.name == link.discoveredName }
        if let only = sameName.count == 1 ? sameName.first : mine.count == 1 ? mine.first : nil {
            chosenSerial = only.serial
            return only.serial
        }
        // Plaud couldn't be asked, but only one recorder was ever set up here, so it is that one.
        if mine.isEmpty, !hasGuessed, let known = keys?.lastSerial, keys?.signatures.count == 1 { hasGuessed = true; return known }
        throw RecorderError.serialNeeded(mine)
    }

    func use(serial: String) { chosenSerial = serial }

    private func accountKey() async throws -> (SecKey, String) {
        guard var current = keys else { throw RecorderError.signInNeeded(tr("Sign in to Plaud first.")) }
        if current.privatePEM == nil {
            events.status(tr("Getting your recorder key"))
            let made = try await ask { try await $0.genKey() }
            current.privatePEM = made.priv; current.publicPEM = made.pub; current.host = made.host
            try current.save()
            keys = current
        }
        guard let pem = current.privatePEM, let publicPEM = current.publicPEM else { throw RecorderError.message(tr("The recorder key is missing.")) }
        let key = try privateKey ?? Crypto.importRSAPrivateKey(pem: Data(pem.utf8))
        privateKey = key
        return (key, publicPEM)
    }

    private func signature(for serial: String) async throws -> String {
        if let known = keys?.signatures[serial] { return known }
        events.status(tr("Registering your recorder"))
        let made = try await ask { try await $0.snSign(serial: serial) }
        keys?.signatures[serial] = made.sig
        keys?.host = made.host
        try keys?.save()
        return made.sig
    }

    /// Calls Plaud. When Plaud refuses, the sign-in is dropped so the next try starts with a new one. Being offline doesn't count as refusing.
    private func ask<T>(_ call: (PlaudAPI) async throws -> T) async throws -> T {
        guard let keys, !keys.token.isEmpty else { throw RecorderError.signInNeeded(tr("Sign in to Plaud again to connect this recorder.")) }
        do { return try await call(PlaudAPI(userToken: keys.token, host: keys.host)) }
        catch let error as URLError { throw RecorderError.message(tr("Plaud couldn't be reached. This is only needed the first time you connect. \(error.localizedDescription)")) }
        catch {
            PlaudLog.write("plaud refused: \(error)")
            self.keys?.token = ""
            try? self.keys?.save()
            PlaudSignIn.forget()
            throw RecorderError.signInNeeded(tr("Plaud didn't accept the sign-in. Connect again to sign in once more."))
        }
    }

    // MARK: Reading and changing

    func info() async throws -> RecorderInfo {
        events.status(tr("Reading the recorder"))
        var new = RecorderInfo()
        new.serial = keys?.lastSerial ?? ""
        new.firmware = link.firmware ?? ""
        new.hasWiFi = link.supportsWiFi
        let battery = try await link.getBattery()
        new.battery = battery.level; new.charging = battery.charging
        if let storage = try? await link.getStorage() { new.freeBytes = storage.free; new.totalBytes = storage.total }
        new.name = (try? await link.getDeviceName()) ?? link.discoveredName ?? ""
        new.batteryMode = await read(.batteryMode)
        new.autoPowerOff = await read(.autoPowerOff)
        new.ambientLevel = await read(.ambientLevel)
        new.callLevel = await read(.callLevel)
        let now = try? await link.getRecordingState()
        if let now, now.recording, now.sessionId > 0 { new.recordingSince = Date(timeIntervalSince1970: Double(now.sessionId)) }
        new.findMy = await read(.findMy).map { $0 > 0 } ?? now?.findMy
        return new
    }

    func files() async throws -> [RecorderFile] {
        let now = try await link.getRecordingState()
        return try await link.listSessions().filter { !(now.recording && $0.sessionId == now.sessionId) && $0.size > 0 }.map {
            // About 4,000 bytes a second. The real length is read from the file after copying.
            RecorderFile(id: "plaud-\($0.sessionId)", date: Date(timeIntervalSince1970: Double($0.sessionId)), duration: Double($0.size) / 4_000, size: $0.size)
        }.sorted { $0.date > $1.date }
    }

    private var knowsMarks = true

    func marks(since: Date) async throws -> [Date] {
        guard knowsMarks else { return [] }
        do {
            let times = try await link.getMarks(from: UInt32(max(0, since.timeIntervalSince1970)), to: UInt32(Date.now.timeIntervalSince1970 + 60))
            return times.map { Date(timeIntervalSince1970: Double($0)) }
        } catch {
            // Older firmware doesn't answer. Waiting for it each time would make every connection slow.
            if case BLEError.timeout = error, link.isConnected { knowsMarks = false; PlaudLog.write("marks: no answer") }
            throw error
        }
    }

    /// Settings this recorder never answers for. Waiting for them each time would make every connection slow.
    private var silent: Set<RecorderSetting> = []

    private func read(_ setting: RecorderSetting) async -> UInt32? {
        guard !silent.contains(setting) else { return nil }
        do { return try await link.readSetting(setting.rawValue) } catch {
            if case BLEError.timeout = error, link.isConnected { silent.insert(setting) }
            return nil
        }
    }

    func set(_ setting: RecorderSetting, to value: UInt32) async throws -> UInt32? {
        let allowed = switch setting {
        case .batteryMode: RecorderSetting.batteryModes.map(\.value)
        case .autoPowerOff: RecorderSetting.powerOffTimes.map(\.value)
        default: [UInt32]()
        }
        guard allowed.contains(value) else { throw RecorderError.message(tr("That value isn't safe to send to the recorder.")) }
        return try await link.writeSetting(setting.rawValue, value)
    }

    func setFindMy(_ on: Bool) async throws -> Bool? {
        try await link.setFindMy(on)
        let state = try await link.getRecordingState()
        return await read(.findMy).map { $0 > 0 } ?? state.findMy
    }

    func rename(_ name: String) async throws -> String { try await link.setDeviceName(name) }

    func stopRecording() async throws { try await link.stopRecording() }
    func setPaused(_ paused: Bool) async throws { try await link.setRecordingPaused(paused) }

    // MARK: Copying

    func stopCopy() { stopping = true; link.cancelTransfer(); wifi?.stop() }

    func delete(_ file: RecorderFile) async throws {
        guard let session = UInt32(file.id.dropFirst("plaud-".count)) else { throw RecorderError.message(tr("That recording has no valid number.")) }
        try await link.deleteFile(session)
    }

    func openWiFi() async throws -> RecorderNetwork {
        events.status(tr("Switching on the recorder's Wi-Fi"))
        let password = try await link.openWiFi()
        guard let session = link.sessionKeys, let serial = keys?.lastSerial else { throw BLEError.message(tr("not connected")) }
        let made = WiFiTransfer(keys: session, token: keys?.userID ?? serial)
        wifi = made
        made.listen()
        return RecorderNetwork(name: "Plaud\(serial.suffix(4))", password: password)
    }

    func waitForWiFi() async throws { try await wifi?.waitUntilReady(seconds: 180) }
    func resumeWiFi() { wifi?.listen() }

    func closeWiFi() async {
        wifi?.stop()
        wifi = nil
        if link.isConnected { do { try await link.closeWiFi() } catch { PlaudLog.write("wifi close: \(error)") } }
    }

    func copy(_ file: RecorderFile, progress: @escaping (Double) -> Void) async throws -> String {
        stopping = false
        guard let session = UInt32(file.id.dropFirst("plaud-".count)) else { throw RecorderError.message(tr("That recording has no valid number.")) }
        let part = AudioFiles.folder.appending(path: "\(file.id).part")
        try await download(RecordingInfo(sessionId: session, size: file.size), to: part, progress: progress)
        let key = try await accountKey().0
        let name = "\(file.id).ogg", target = AudioFiles.folder.appending(path: name)
        defer { try? FileManager.default.removeItem(at: part) }
        try await Task.detached(priority: .userInitiated) {
            let clear = try Crypto.decryptRecordingFile(Data(contentsOf: part), privateKey: key)
            // The encryption can't show damage, but the audio file's own checksums can.
            guard Crypto.isCompleteOgg(clear) else { throw RecorderError.message(tr("A recording arrived damaged. It is still on the recorder, so sync again.")) }
            try clear.write(to: target, options: .atomic)
        }.value
        return name
    }

    /// What has arrived is kept on disk, so a broken copy continues where it stopped, even after a restart of the app.
    private func download(_ recording: RecordingInfo, to part: URL, progress: @escaping (Double) -> Void) async throws {
        let size = Int(recording.size)
        var tries = 0
        while true {
            var saved = (try? Data(contentsOf: part)) ?? Data()
            if saved.count > size { saved = Data() }
            if saved.count == size { return }
            if saved.isEmpty { try Data().write(to: part) }
            let handle = try FileHandle(forWritingTo: part)
            try handle.seekToEnd()
            defer { try? handle.close() }
            var shown = -1, waiting = Data(), broken: Error?
            func flush() {
                guard broken == nil, !waiting.isEmpty else { return }
                do { try handle.write(contentsOf: waiting); waiting.removeAll() } catch { broken = error }
            }
            let before = saved.count
            var got = before
            do {
                if let wifi, wifi.isReady {
                    try await wifi.fetch(session: recording.sessionId, from: before, size: size) { chunk in
                        waiting.append(chunk)
                        got += chunk.count
                        if waiting.count > 1 << 20 { flush() }
                        let percent = got * 100 / size
                        if percent != shown { shown = percent; progress(Double(percent) / 100) }
                    }
                    flush()
                    if let broken { throw broken }
                    return
                }
                _ = try await link.pullFile(recording, existing: saved, onChunk: { chunk in
                    waiting.append(chunk)
                    got += chunk.count
                    if waiting.count > 65_536 { flush() }
                }, onProgress: { have, _ in
                    let percent = have * 100 / size
                    if percent != shown { shown = percent; progress(Double(percent) / 100) }
                })
                flush()
                if let broken { throw broken }
                return
            } catch let error as BLEError where error.isRetryable {
                flush()
                if stopping { throw BLEError.cancelled }
                // Only attempts that bring nothing count, so a long recording over a weak link still arrives.
                tries = got > before ? 0 : tries + 1
                guard tries < 3 else { throw error }
                PlaudLog.write("copy of \(recording.sessionId) interrupted: \(error)")
                // Over Wi-Fi, Bluetooth is still fine and takes over by itself.
                if wifi == nil || !link.isConnected { link.disconnect(); try await open() }
            } catch { flush(); throw error }
        }
    }
}
