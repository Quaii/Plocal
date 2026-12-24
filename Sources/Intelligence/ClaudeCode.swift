import Foundation

/// Anthropic only lets its own programs use a Claude plan. One of them is Claude Code, so the Mac app asks the user's own copy of it, unchanged.
/// The sign-in belongs to Claude Code. Plocal never sees it.
enum ClaudeCode {
    static let models = ["sonnet", "opus", "haiku"], site = URL(string: "https://code.claude.com/docs/en/setup")!

    enum Event: Equatable { case words(String), end(String), failed(String, isSignIn: Bool), other }

    /// Reads one line of what Claude Code prints.
    static func event(_ line: String) -> Event {
        guard let all = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return .other }
        switch all["type"] as? String {
        case "stream_event":
            let delta = (all["event"] as? [String: Any])?["delta"] as? [String: Any]
            return delta?["type"] as? String == "text_delta" ? .words(delta?["text"] as? String ?? "") : .other
        case "assistant" where all["error"] as? String == "authentication_failed": return .failed("", isSignIn: true)
        case "result":
            let text = all["result"] as? String ?? ""
            return all["is_error"] as? Bool == true || all["subtype"] as? String != "success" ? .failed(text, isSignIn: false) : .end(text)
        default: return .other
        }
    }

    /// Without tools, settings or a saved conversation: it only reads the text and answers.
    static func arguments(rules: String, model: String) -> [String] {
        ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--tools", "", "--system-prompt", rules, "--no-session-persistence",
         "--setting-sources", "", "--strict-mcp-config", "--disable-slash-commands", "--model", model]
    }

    #if os(macOS)
    static var program: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"].first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(filePath: $0) }
    }

    private static func prepare(_ arguments: [String]) throws -> Process {
        guard let program else { throw AppError(tr("Install Claude Code on this Mac first.")) }
        let folder = FileManager.default.temporaryDirectory.appending(path: "ClaudeCode", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = program; process.arguments = arguments
        // An empty folder, so it finds nothing of the user's to read.
        process.currentDirectoryURL = folder
        var surroundings = ProcessInfo.processInfo.environment
        surroundings["PATH"] = "\(program.deletingLastPathComponent().path):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        process.environment = surroundings
        process.standardError = FileHandle.nullDevice
        return process
    }

    static func isSignedIn() async -> Bool {
        struct Status: Decodable { let loggedIn: Bool }
        guard let process = try? prepare(["auth", "status", "--json"]) else { return false }
        let out = Pipe()
        process.standardOutput = out; process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        var data = Data()
        do { for try await byte in out.fileHandleForReading.bytes { data.append(byte) } } catch { return false }
        return (try? JSONDecoder().decode(Status.self, from: data))?.loggedIn == true
    }

    /// Claude Code opens Anthropic's own page and waits for it.
    static func signIn() async throws {
        let process = try prepare(["auth", "login"]), input = Pipe()
        process.standardOutput = FileHandle.nullDevice; process.standardInput = input
        await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                process.terminationHandler = { _ in done.resume() }
                do { try process.run() } catch { process.terminationHandler = nil; done.resume(); return }
                Task { try? await Task.sleep(for: .seconds(600)); if process.isRunning { process.terminate() } }
            }
        } onCancel: { if process.isRunning { process.terminate() } }
        withExtendedLifetime(input) {}
        guard await isSignedIn() else { throw AppError(tr("The sign-in wasn't completed. Try again.")) }
    }

    static func answer(rules: String, prompt: String, model: String, written: (@MainActor (String) -> Void)?) async throws -> String {
        let process = try prepare(arguments(rules: rules, model: model)), input = Pipe(), out = Pipe()
        process.standardInput = input; process.standardOutput = out
        try process.run()
        let writer = Task.detached { try? input.fileHandleForWriting.write(contentsOf: Data(prompt.utf8)); try? input.fileHandleForWriting.close() }
        defer { writer.cancel(); if process.isRunning { process.terminate() } }
        return try await withTaskCancellationHandler {
            var made = "", needsSignIn = false
            for try await line in out.fileHandleForReading.bytes.lines {
                switch event(line) {
                case .words(let more): made += more; await written?(made)
                case .end(let whole): return whole.isEmpty ? made : whole
                case .failed(_, isSignIn: true): needsSignIn = true
                case .failed(let why, _):
                    throw AppError(needsSignIn ? tr("Claude Code isn't signed in. Sign in with Claude in Plocal's settings on the Mac.") : tr("\("Claude Code") says: \(why)"))
                case .other: break
                }
            }
            try Task.checkCancellation()
            throw AppError(tr("\("Claude Code") stopped in the middle of the answer. Try again."))
        } onCancel: { if process.isRunning { process.terminate() } }
    }
    #endif
}
