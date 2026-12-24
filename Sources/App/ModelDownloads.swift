import FluidAudio
import UIKit

/// iOS wakes the app through this when downloads have finished while it was away.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession id: String, completionHandler: @escaping () -> Void) {
        guard id == ModelDownloads.id else { return completionHandler() }
        ModelDownloads.shared.wake(completionHandler)
    }

    func applicationWillTerminate(_ application: UIApplication) {
        PhoneRecorder.shared.closeFile()
        RecordingActivity.endAllNow()
    }
}

/// Lets iOS itself download the speech models, at full speed also when the app is in the background or was closed by iOS.
@MainActor
final class ModelDownloads: NSObject {
    static let shared = ModelDownloads()
    nonisolated static let id = "local.plaud.models"

    private struct Job {
        var left: [String: ModelFile]
        let total: Int64
        var arrived: Int64, arriving: [String: Int64] = [:]
        var tries: [String: Int] = [:]
        let report: (Double) -> Void
        var end: CheckedContinuation<Void, Error>?
        var result: Result<Void, Error>?
    }
    private var jobs: [SpeechModel: Job] = [:]
    private var hasOpened = false
    /// While held, files stay where they are until the user lets them go on.
    private(set) var isHeld = false
    var isBusy: Bool { !jobs.isEmpty }

    private var change: Task<Void, Never>?

    /// iOS goes on loading what an app only suspends, so pausing stops the files and keeps what has arrived. Going on continues from there.
    func hold(_ on: Bool) {
        isHeld = on
        guard isBusy else { return }
        let before = change
        // One after the other, because pausing takes a moment and the button may be tapped again before that.
        change = Task { await before?.value; if isHeld == on { on ? await halt { _ in true } : await startMissing() } }
    }

    /// Stops files and keeps what has arrived of them.
    private func halt(_ which: (String) -> Bool) async {
        for task in await session.allTasks {
            guard let label = task.taskDescription, which(label), task.state == .running || task.state == .suspended else { continue }
            guard let task = task as? URLSessionDownloadTask, let (model, path) = Self.parts(task) else { task.cancel(); continue }
            if let data = await task.cancelByProducingResumeData() { Self.keep(data, for: path) } else { jobs[model]?.arriving[path] = nil }
        }
    }

    /// Starts every file that isn't here and isn't being loaded.
    private func startMissing() async {
        let running = Set(await session.allTasks.filter { $0.state == .running }.compactMap(\.taskDescription))
        guard !isHeld else { return }
        for (model, job) in jobs where job.result == nil {
            for file in job.left.values where !running.contains(Self.label(model, file.path)) { start(file, for: model) }
        }
    }

    private var finishEvents: (() -> Void)?
    /// Whether finished files are still being made ready for use.
    var isPreparing: () -> Bool = { false }

    private lazy var session: URLSession = {
        let setup = URLSessionConfiguration.background(withIdentifier: Self.id)
        setup.isDiscretionary = false
        setup.sessionSendsLaunchEvents = true
        return URLSession(configuration: setup, delegate: self, delegateQueue: .main)
    }()

    func wake(_ done: @escaping () -> Void) { finishEvents = done; _ = session }

    /// Brings all files of a model to where the speech library looks for them.
    func fetch(_ model: SpeechModel, report: @escaping (Double) -> Void) async throws {
        let files = try await Self.files(of: model)
        let missing = files.filter { !$0.isHere }
        guard !missing.isEmpty else { return }
        let total = files.reduce(0) { $0 + $1.size }
        jobs[model] = Job(left: Dictionary(uniqueKeysWithValues: missing.map { ($0.path, $0) }), total: total, arrived: total - missing.reduce(0) { $0 + $1.size }, report: report)
        defer { jobs[model] = nil }
        _ = await session.allTasks
        // Files that arrived while the app was closed are handed over right after the session opens.
        if !hasOpened { hasOpened = true; try await Task.sleep(for: .seconds(1)) }
        await change?.value
        progress(model)
        if isHeld { await halt { _ in true } } else { await startMissing() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { end in
                if let result = jobs[model]?.result { end.resume(with: result) } else { jobs[model]?.end = end; finishIfComplete(model) }
            }
        } onCancel: { Task { @MainActor in self.stop(model) } }
    }

    private func start(_ file: ModelFile, for model: SpeechModel) {
        let rest = Self.rest(file.path)
        let task = (try? Data(contentsOf: rest)).map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: file.url)
        try? FileManager.default.removeItem(at: rest)
        task.taskDescription = Self.label(model, file.path)
        task.countOfBytesClientExpectsToReceive = file.size
        task.resume()
    }

    private func stop(_ model: SpeechModel) {
        let start = Self.label(model, ""), before = change
        change = Task { await before?.value; await halt { $0.hasPrefix(start) } }
        finish(model, .failure(CancellationError()))
    }

    private func finish(_ model: SpeechModel, _ result: Result<Void, Error>) {
        guard jobs[model]?.result == nil else { return }
        jobs[model]?.result = result
        jobs[model]?.end?.resume(with: result)
        jobs[model]?.end = nil
    }

    private func finishIfComplete(_ model: SpeechModel) { if jobs[model]?.left.isEmpty == true { finish(model, .success(())) } }

    private func progress(_ model: SpeechModel) {
        guard let job = jobs[model], job.total > 0 else { return }
        job.report(min(1, Double(job.arrived + job.arriving.values.reduce(0, +)) / Double(job.total)))
    }

    // MARK: Labels and leftovers

    nonisolated private static func label(_ model: SpeechModel, _ path: String) -> String { "\(model.rawValue)|\(path)" }
    nonisolated private static func parts(_ task: URLSessionTask) -> (model: SpeechModel, path: String)? {
        guard let parts = task.taskDescription?.split(separator: "|", maxSplits: 1), parts.count == 2, let model = SpeechModel(rawValue: String(parts[0])) else { return nil }
        return (model, String(parts[1]))
    }
    /// What iOS needs to go on with a file that was stopped half way.
    private static func rest(_ path: String) -> URL { AppFolder.url.appending(path: "SpeechModels/\(path.replacing("/", with: "_")).resume") }
    private static func keep(_ data: Data, for path: String) { try? data.write(to: rest(path)) }

    // MARK: Which files

    private static func list(of model: SpeechModel) -> URL { model.folder.appending(path: "files.json") }
    private static func known(_ model: SpeechModel) -> [ModelFile]? { (try? Data(contentsOf: list(of: model))).flatMap { try? JSONDecoder().decode([ModelFile].self, from: $0) } }
    /// Everything has arrived, so there is nothing left to load.
    static func isComplete(_ model: SpeechModel) -> Bool { known(model).map { !$0.isEmpty && $0.allSatisfy(\.isHere) } ?? false }

    private static func files(of model: SpeechModel) async throws -> [ModelFile] {
        if let known = known(model) { return known }
        let list = list(of: model)
        if let whisper = Whisper(model) {
            let files = try await whisper.files()
            try FileManager.default.createDirectory(at: model.folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(files).write(to: list)
            return files
        }
        guard let source = model.source else { throw URLError(.badURL) }
        let repo = source.repo
        struct Entry: Decodable { let type: String, path: String, size: Int64? }
        let page = try ModelRegistry.apiModels(repo.remotePath, "tree/\(repo.revision)" + (repo.subPath.map { "/\($0)" } ?? "") + "?recursive=true")
        let (data, answer) = try await URLSession.shared.data(from: page)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let target = source.folder.appending(path: repo.folderName, directoryHint: .isDirectory)
        let base = String(target.path.dropFirst(AppFolder.url.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let files: [ModelFile] = try JSONDecoder().decode([Entry].self, from: data).compactMap { entry in
            let inside = repo.subPath.map { entry.path.hasPrefix($0 + "/") ? String(entry.path.dropFirst($0.count + 1)) : entry.path } ?? entry.path
            guard entry.type == "file", let size = entry.size, size > 0, isWanted(inside, needed: source.needed) else { return nil }
            let escaped = entry.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? entry.path
            return ModelFile(url: try ModelRegistry.resolveModel(repo.remotePath, escaped, revision: repo.revision), path: "\(base)/\(inside)", size: size)
        }
        guard !files.isEmpty else { throw URLError(.cannotParseResponse) }
        // The library only trusts a folder with a fixed version if it carries that version's name.
        if repo.revision != "main" {
            let marker = target.appending(path: ".fluidaudio-revision"), stamp = repo.revision + "\n"
            if (try? String(contentsOf: marker, encoding: .utf8)) != stamp {
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                try Data(stamp.utf8).write(to: marker)
            }
        }
        if model == .separation {
            // Without this note about their age, the library would delete the files and load them itself.
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try Data((ModelNames.Nemotron3.weightsVersion + "\n").utf8).write(to: target.appending(path: ModelNames.Nemotron3.weightsVersionFile))
        }
        try FileManager.default.createDirectory(at: model.folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(files).write(to: list)
        return files
    }

    /// Anything missed here is fetched by the library itself afterwards.
    nonisolated static func isWanted(_ path: String, needed: Set<String>) -> Bool {
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return false }
        if needed.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return true }
        return !path.contains("/") && (path.hasSuffix(".json") || path.hasSuffix(".txt"))
    }
}

extension ModelDownloads: URLSessionDownloadDelegate {
    // The session calls all of these on the main queue.
    nonisolated func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didWriteData new: Int64, totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64) {
        MainActor.assumeIsolated {
            guard let (model, path) = Self.parts(task), jobs[model]?.left[path] != nil else { return }
            jobs[model]?.arriving[path] = written
            progress(model)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated {
            guard let (model, path) = Self.parts(task), (task.response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true else { return }
            let place = AppFolder.url.appending(path: path), files = FileManager.default
            if let file = jobs[model]?.left[path], ModelFile.size(of: location) != file.size { return }
            do {
                try files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                for old in [place, place.appendingPathExtension("partial"), place.appendingPathExtension("partial.etag")] { try? files.removeItem(at: old) }
                try files.moveItem(at: location, to: place)
            } catch { PlaudLog.write("model file not saved: \(error)"); return }
            guard let file = jobs[model]?.left.removeValue(forKey: path) else { return }
            jobs[model]?.arriving[path] = nil
            jobs[model]?.arrived += file.size
            progress(model)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            guard let (model, path) = Self.parts(task) else { return }
            if let data = (error as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { Self.keep(data, for: path) }
            guard let file = jobs[model]?.left[path], jobs[model]?.result == nil else { return finishIfComplete(model) }
            // Stopped on purpose. It goes on when the user wants it to.
            if (error as? URLError)?.code == .cancelled { return }
            // It didn't arrive whole. Broken connections are ordinary, so it goes on a few times.
            jobs[model]?.arriving[path] = nil
            let tries = (jobs[model]?.tries[path] ?? 0) + 1
            jobs[model]?.tries[path] = tries
            PlaudLog.write("model file \(path), try \(tries): \(error.map { "\($0)" } ?? "answer \((task.response as? HTTPURLResponse)?.statusCode ?? 0)")")
            if tries < 4 { start(file, for: model) } else { finish(model, .failure(error ?? URLError(.badServerResponse))) }
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            // Uses the short time iOS gives to make the model ready, too.
            for _ in 0..<40 { try? await Task.sleep(for: .milliseconds(500)); if !isPreparing() { break } }
            finishEvents?(); finishEvents = nil
        }
    }
}

private extension SpeechModel {
    /// Where the files come from, the folder the library is given, and the parts it needs. Whisper has its own list.
    var source: (repo: Repo, folder: URL, needed: Set<String>)? {
        switch self {
        case .ultra: (.parakeetUltra, folder, ModelNames.ASR.requiredModelsV3())
        case .redux: (.parakeetRedux, folder, ModelNames.ASR.requiredModelsV3())
        case .cohere: (Self.cohereFiles, folder.appending(path: "model"), ModelNames.CohereTranscribe.requiredModelsNanoWithWordTimestamps)
        case .separation: (.nemotron3Diarization, folder, ["\(SpeakerTrack.version.hubSubdirectory)/\(SpeakerTrack.version.modelFileName)", ModelNames.Nemotron3.silenceEmbeddingFile, ModelNames.Nemotron3.preEncodeProjectionFile])
        case .speakers: (.diarizer, folder, ModelNames.OfflineDiarizer.requiredModels)
        case .whisper, .whisperLarge, .whisperSmall: nil
        }
    }
}
