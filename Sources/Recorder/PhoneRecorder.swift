import AVFoundation
import SwiftData
import UIKit

/// Records with the iPhone's own microphone, also while the app is in the background, and makes a note of it.
@MainActor @Observable
final class PhoneRecorder: NSObject, AVAudioRecorderDelegate {
    static let shared = PhoneRecorder()

    private(set) var live: LiveRecording?
    /// After Stop, while the file is made smaller.
    private(set) var isSaving = false
    private var isStarting = false
    var problem: String?
    /// The microphone belongs to this recording.
    var isOn: Bool { live != nil || isStarting }

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var current: Pending?
    @ObservationIgnored private var library: ModelContext?
    @ObservationIgnored private var added: (Recording) -> Void = { _ in }
    @ObservationIgnored private let activity = RecordingActivity(isPhone: true)
    /// Paused by a call and not by the user.
    @ObservationIgnored private var wasInterrupted = false

    /// What is being recorded. It is written down, so that nothing is lost when the app is closed in the middle.
    private struct Pending: Codable { let key: String, date: Date }
    private static let pendingKey = "phoneRecordings"
    private static var pending: [Pending] {
        get { UserDefaults.standard.data(forKey: pendingKey).flatMap { try? JSONDecoder().decode([Pending].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: pendingKey) }
    }
    /// Uncompressed while it runs. A compressed file can't be read at all when it wasn't closed properly.
    private static func raw(_ key: String) -> URL { AudioFiles.folder.appending(path: "\(key).caf") }

    func start(library: ModelContext, added: @escaping (Recording) -> Void) {
        guard self.library == nil else { return }
        self.library = library
        self.added = added
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(audioWasReset), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        showActivity()
        let left = Self.pending
        if !left.isEmpty { Task { for one in left where one.key != current?.key { await save(one) } } }
    }

    func showActivity(again: Bool = false) { activity.show(live, recorder: "iPhone", picture: "", again: again) }

    // MARK: Buttons

    func record() async {
        guard !isOn, !isSaving else { return }
        problem = nil
        isStarting = true
        defer { isStarting = false }
        guard await AVAudioApplication.requestRecordPermission() else { problem = tr("Allow the microphone for Plocal in the Settings app, then try again."); return }
        // An hour takes about 230 MB until it is stopped.
        guard DiskSpace.has(300_000_000) else { problem = DiskSpace.full; return }
        let new = Pending(key: UUID().uuidString, date: .now)
        do {
            // Switching the audio on can take seconds, so it must not hold up the screen.
            try await Task.detached {
                let session = AVAudioSession.sharedInstance()
                // Sound from other apps doesn't end the recording this way.
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers])
                try session.setActive(true)
            }.value
            let recorder = try AVAudioRecorder(url: Self.raw(new.key), settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 32_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ])
            recorder.delegate = self
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
            current = new
            Self.pending.append(new)
            wasInterrupted = false
            live = LiveRecording(clockStart: .now, began: .now)
            showActivity()
        } catch {
            PlaudLog.write("iPhone recording not started: \(error)")
            try? FileManager.default.removeItem(at: Self.raw(new.key))
            release()
            problem = tr("The microphone couldn't be started.")
        }
    }

    func togglePause() {
        guard let recorder, live != nil else { return }
        wasInterrupted = false
        if live?.isPaused == true { resume() } else { recorder.pause(); live?.pause(); showActivity() }
    }

    func stop() {
        guard let current else { return }
        // Without its delegate, the end isn't reported a second time.
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        self.current = nil
        live = nil
        showActivity()
        release()
        Task { await save(current) }
    }

    /// iOS closes the app. The note is made the next time it opens.
    func closeFile() { recorder?.stop() }

    // MARK: Behind them

    private func resume() {
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let recorder, recorder.record() else { PlaudLog.write("iPhone recording not resumed"); return }
        live?.resume()
        showActivity()
    }

    private func release() { Task.detached { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } }

    private func save(_ done: Pending) async {
        isSaving = true
        let time = BackgroundTime()
        defer { isSaving = false; time.end() }
        let raw = Self.raw(done.key), small = AudioFiles.folder.appending(path: "\(done.key).m4a"), key = done.key
        // The app may have been closed after the file was made smaller.
        var file = small
        if FileManager.default.fileExists(atPath: raw.path) { file = await Task.detached { AudioFiles.compressed(raw, key: key) }.value ?? raw }
        guard let library else { return }
        let isThere = ((try? library.fetchCount(FetchDescriptor<Recording>(predicate: #Predicate { $0.key == key }))) ?? 0) > 0
        guard !isThere, let seconds = await AudioFiles.duration(of: file), seconds >= 1 else {
            // Nothing was said in less than a second.
            if !isThere { try? FileManager.default.removeItem(at: file) }
            Self.pending.removeAll { $0.key == key }
            return
        }
        let note = Recording(key: key, title: tr("Recording \(done.date.formatted(.inApp.day().month(.abbreviated).year().hour().minute()))"), date: done.date, duration: seconds, fileName: file.lastPathComponent, source: .iphone)
        note.hasPlaceholderTitle = true
        library.insert(note)
        do { try library.save() } catch {
            // The file stays, and the next start tries again.
            library.delete(note)
            problem = DiskSpace.explain(error) ?? error.localizedDescription
            return
        }
        Self.pending.removeAll { $0.key == key }
        added(note)
    }

    @objc nonisolated private func interrupted(_ notification: Notification) {
        let info = notification.userInfo
        guard let raw = info?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let goesOn = AVAudioSession.InterruptionOptions(rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0).contains(.shouldResume)
        Task { @MainActor in
            guard live != nil else { return }
            if type == .began {
                guard live?.isPaused == false else { return }
                wasInterrupted = true
                recorder?.pause()
                live?.pause()
                showActivity()
            } else if wasInterrupted, goesOn { wasInterrupted = false; resume() }
        }
    }

    @objc nonisolated private func audioWasReset() { Task { @MainActor in stop() } }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) { Task { @MainActor in stop() } }
    /// It ended by itself, for example without storage.
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) { Task { @MainActor in stop() } }
}
