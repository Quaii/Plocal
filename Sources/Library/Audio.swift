import AVFoundation
import Observation

struct SoundMissing: LocalizedError { var errorDescription: String? { tr("The sound of this recording is missing.") } }
struct SoundLocked: LocalizedError { var errorDescription: String? { tr("The sound couldn't be read just now. It is tried again when you open the app.") } }

/// Why a recording can't be played. A file that is gone is not a broken one.
enum SoundProblem: Equatable {
    case missing, locked, damaged

    var title: String {
        switch self {
        #if os(macOS)
        case .missing: tr("The audio isn't on this Mac")
        #else
        case .missing: tr("The audio isn't on this iPhone")
        #endif
        case .locked: tr("The audio can't be read right now")
        case .damaged: tr("The audio file is damaged")
        }
    }

    /// Call it when a file didn't open. If it is there and can be read, what is inside has to be broken.
    static func of(_ url: URL) -> SoundProblem {
        do { try AudioFiles.check(url); return .damaged } catch is SoundMissing { return .missing } catch { return .locked }
    }
}

enum AudioFiles {
    static let folder: URL = {
        let url = AppFolder.url.appending(path: "Audio", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func copy(_ source: URL, as name: String) throws {
        let target = folder.appending(path: name)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.copyItem(at: source, to: target)
    }

    /// Whether there is any sound in the file. The system only gives a number as the reason when there isn't.
    static func isThere(_ url: URL) -> Bool { ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int ?? 0) > 0 }

    static func check(_ url: URL) throws {
        guard isThere(url) else { throw SoundMissing() }
        // A locked iPhone may refuse to read files that are there.
        do { let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }; _ = try file.read(upToCount: 1) } catch { PlaudLog.write("sound not readable: \(error)"); throw SoundLocked() }
    }

    static func duration(of url: URL) async -> Double? {
        // Opening the file for reading gives the exact length. The other way only estimates it for the recorder's format.
        if let file = try? AVAudioFile(forReading: url), file.length > 0 { return Double(file.length) / file.processingFormat.sampleRate }
        guard let seconds = try? await AVURLAsset(url: url).load(.duration).seconds, seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }

    /// Turns uncompressed sound into AAC, which needs about a tenth of the space. Returns nil and keeps the file as it is if there is nothing to gain or it fails.
    static func compressed(_ url: URL, key: String) -> URL? {
        guard let source = try? AVAudioFile(forReading: url), source.length > 0 else { return nil }
        let format = source.processingFormat, kind = source.fileFormat.streamDescription.pointee.mFormatID
        guard [kAudioFormatLinearPCM, kAudioFormatAppleLossless, kAudioFormatFLAC].contains(kind), format.channelCount <= 2, (16_000...48_000).contains(format.sampleRate) else { return nil }
        let part = folder.appending(path: "\(key)-small.m4a"), target = folder.appending(path: "\(key).m4a")
        do {
            try encode(source, to: part)
            let made = try AVAudioFile(forReading: part)
            guard abs(Double(made.length) / made.processingFormat.sampleRate - Double(source.length) / format.sampleRate) < 0.5 else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: part, to: target)
            return target
        } catch {
            try? FileManager.default.removeItem(at: part)
            return nil
        }
    }

    /// Writes the sound as AAC.
    static func encode(_ source: AVAudioFile, to target: URL) throws {
        let format = source.processingFormat
        try autoreleasepool {
            // The file is only complete once this is closed at the end of the pool.
            let out = try AVAudioFile(forWriting: target, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount,
                                                                     AVEncoderBitRatePerChannelKey: format.sampleRate < 32_000 ? 32_000 : 64_000], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else { throw CocoaError(.fileWriteUnknown) }
            while source.framePosition < source.length {
                try source.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try out.write(from: buffer)
            }
        }
    }

    /// Copies a file picked in Files into the app and returns a library entry for it.
    @MainActor
    static func importFile(_ url: URL) async throws -> Recording {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let key = UUID().uuidString
        var name = "\(key).\(url.pathExtension.isEmpty ? "m4a" : url.pathExtension)"
        try copy(url, as: name)
        var target = folder.appending(path: name)
        if let small = await Task.detached(operation: { compressed(target, key: key) }).value { target = small; name = small.lastPathComponent }
        do {
            guard let seconds = await duration(of: target) else { throw CocoaError(.fileReadCorruptFile) }
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            let made = Recording(key: key, title: url.deletingPathExtension().lastPathComponent, date: date, duration: seconds, fileName: name, source: .imported)
            // A file name is rarely a good title, so a written one replaces it.
            made.hasPlaceholderTitle = true
            return made
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }
}

@MainActor @Observable
final class Player {
    private(set) var isPlaying = false
    private(set) var time = 0.0
    private(set) var problem: SoundProblem?
    var rate: Float = 1 { didSet { if isPlaying { player?.rate = rate } } }
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    func load(_ url: URL) {
        guard player == nil else { return }
        do {
            let new = try AVAudioPlayer(contentsOf: url)
            new.enableRate = true
            new.prepareToPlay()
            player = new
            problem = nil
        } catch {
            let found = SoundProblem.of(url)
            if problem != found { PlaudLog.write("player: \(url.lastPathComponent) is \(found): \(error)") }
            problem = found
        }
    }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard let player else { return }
        #if os(iOS)
        // This would switch the microphone off in the middle of a recording. Sound can be played beside it anyway.
        if !PhoneRecorder.shared.isOn {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        #endif
        player.rate = rate
        isPlaying = player.play()
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let player = self.player, !Task.isCancelled else { return }
                if player.isPlaying { self.time = player.currentTime } else {
                    self.isPlaying = false
                    self.time = 0
                    return
                }
            }
        }
    }

    func pause() {
        ticker?.cancel()
        player?.pause()
        isPlaying = false
    }

    func seek(_ to: Double) {
        guard let player else { return }
        player.currentTime = min(max(0, to), max(0, player.duration - 0.05))
        time = player.currentTime
    }
}

#if os(iOS)
/// The iPhone's microphone for a few words, to dictate a question or to learn a voice. PhoneRecorder makes whole recordings with it.
@MainActor
final class Dictation {
    enum Failure: Error { case denied, unavailable, recording }
    private var recorder: AVAudioRecorder?
    /// Ended before the microphone was even on.
    private var isOver = false

    /// Asks for the microphone the first time it is used.
    func start() async throws {
        guard !PhoneRecorder.shared.isOn else { throw Failure.recording }
        guard await AVAudioApplication.requestRecordPermission() else { throw Failure.denied }
        // Switching the audio on can take seconds, so it must not hold up the screen.
        try await Task.detached {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
        }.value
        guard !Task.isCancelled, !isOver else { return stop() }
        let recorder = try AVAudioRecorder(url: .temporaryDirectory.appending(path: "\(UUID().uuidString).m4a"), settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
        ])
        guard recorder.record() else { throw Failure.unavailable }
        self.recorder = recorder
    }

    /// Ends the dictation and returns its sound file, which the caller deletes.
    func finish() -> URL? {
        let url = recorder?.url
        isOver = true
        stop()
        return url
    }

    func discard() { if let url = finish() { try? FileManager.default.removeItem(at: url) } }

    private func stop() {
        recorder?.stop()
        recorder = nil
        // This can take a moment too.
        Task.detached { if await !PhoneRecorder.shared.isOn { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } }
    }
}
#endif
