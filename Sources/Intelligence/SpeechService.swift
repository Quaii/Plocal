import Foundation
import UniformTypeIdentifiers

/// How far a transcription is. Nil parts can't be measured, so the screen shows that it is working instead of a made-up number.
enum TranscribingStage: Equatable, Sendable {
    /// Loading the speech model, which takes longest the first time.
    case preparing
    case sending(Double)
    case listening(Double?)
    case speakers(Double)

    var label: String {
        switch self {
        case .preparing: tr("Getting the speech model ready")
        case .sending: tr("Sending the recording")
        case .listening: tr("Transcribing")
        case .speakers: tr("Telling the speakers apart")
        }
    }
    var part: Double? { switch self { case .preparing: nil; case .sending(let part), .speakers(let part): part; case .listening(let part): part } }
}

/// Sends a recording to the user's provider and brings back timed words.
extension Account {
    typealias Report = @Sendable (TranscribingStage) -> Void

    func transcribe(_ file: URL, languages: [String] = SpokenLanguages.chosen, report: @escaping Report = { _ in }) async throws -> [Transcript.Word] {
        guard service.can(.speech) else { throw AppError(tr("\(service.name) can't transcribe recordings.")) }
        switch service {
        case .elevenlabs, .deepgram, .mistral, .grok: return try await wholeFile(file, languages, report)
        case .assemblyai, .soniox, .gladia: return try await job(file, languages, report)
        default: return try await inParts(file, languages, report)
        }
    }

    // MARK: Providers that answer right away

    private func wholeFile(_ file: URL, _ languages: [String], _ report: @escaping Report) async throws -> [Transcript.Word] {
        let sent: @Sendable (Double) -> Void = { report($0 < 1 ? .sending($0) : .listening(nil)) }
        switch service {
        case .deepgram:
            var request = try request("listen", Self.deepgramQuery(speechModel, languages), method: "POST")
            request.setValue(Self.type(of: file), forHTTPHeaderField: "Content-Type")
            return try Self.deepgramWords(try await send(request, body: try Data(contentsOf: file), sent: sent))
        case .elevenlabs:
            var fields = [("model_id", speechModel), ("diarize", "true"), ("timestamps_granularity", "word"), ("tag_audio_events", "false")]
            if let first = languages.first { fields.append(("language_code", first)) }
            if speechModel.hasPrefix("scribe_v3") { fields += languages.dropFirst().map { ("secondary_language_codes", $0) } }
            return try Self.elevenWords(try await upload("speech-to-text", fields, file, sent: sent))
        case .grok:
            var fields = [("model", speechModel), ("diarize", "true")]
            if languages.count == 1 { fields += [("language", languages[0]), ("format", "true")] }
            return try Self.grokWords(try await upload("stt", fields, file, sent: sent))
        default:
            var fields = [("model", speechModel), ("diarize", "true"), ("timestamp_granularities", "segment")]
            if languages.count == 1 { fields.append(("language", languages[0])) } else { fields += languages.prefix(5).map { ("languages", $0) } }
            return try Self.openWords(try await upload("audio/transcriptions", fields, file, sent: sent), start: 0, duration: 0)
        }
    }

    static func deepgramQuery(_ model: String, _ languages: [String]) -> [URLQueryItem] {
        var query = [("model", model), ("smart_format", "true"), ("diarize_model", "latest"), ("language", languages.count == 1 ? languages[0] : "multi")]
        if languages.count > 1 { query += languages.map { ("language_hint", $0) } }
        return query.map { URLQueryItem(name: $0.0, value: $0.1) }
    }

    // MARK: Providers that work in the background

    private func job(_ file: URL, _ languages: [String], _ report: @escaping Report) async throws -> [Transcript.Word] {
        let sent: @Sendable (Double) -> Void = { report($0 < 1 ? .sending($0) : .listening(nil)) }
        struct Made: Decodable { let id: String }
        switch service {
        case .assemblyai:
            struct Upload: Decodable { let upload_url: String }
            var request = try request("upload", method: "POST")
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let place = try JSONDecoder().decode(Upload.self, from: try await send(request, body: try Data(contentsOf: file), sent: sent))
            var body: [String: Any] = ["audio_url": place.upload_url, "speech_models": [speechModel], "speaker_labels": true, "punctuate": true]
            if languages.count == 1 { body["language_code"] = languages[0] } else {
                body["language_detection"] = true
                if speechModel == "universal-2" { body["language_detection_options"] = ["code_switching": true] } else if !languages.isEmpty { body["language_codes"] = languages }
            }
            let made = try JSONDecoder().decode(Made.self, from: try await send(try self.request("transcript", method: "POST"), json: body))
            let result = try await finished("transcript/\(made.id)", done: "completed")
            await discard("transcript/\(made.id)")
            return try Self.assemblyWords(result)
        case .gladia:
            struct Upload: Decodable { let audio_url: String }
            let place = try JSONDecoder().decode(Upload.self, from: try await upload("upload", [], file, field: "audio", sent: sent))
            let body: [String: Any] = ["audio_url": place.audio_url, "model": speechModel, "diarization": true,
                                       "language_config": ["languages": languages, "code_switching": languages.count != 1 && speechModel != "solaria-3"]]
            let made = try JSONDecoder().decode(Made.self, from: try await send(try request("pre-recorded", method: "POST"), json: body))
            let result = try await finished("pre-recorded/\(made.id)", done: "done")
            await discard("pre-recorded/\(made.id)")
            return try Self.gladiaWords(result)
        default:
            let place = try JSONDecoder().decode(Made.self, from: try await upload("files", [], file, sent: sent))
            do {
                let body: [String: Any] = ["model": speechModel, "file_id": place.id, "language_hints": languages, "enable_speaker_diarization": true, "enable_language_identification": true]
                let made = try JSONDecoder().decode(Made.self, from: try await send(try request("transcriptions", method: "POST"), json: body))
                _ = try await finished("transcriptions/\(made.id)", done: "completed")
                let result = try await send(try request("transcriptions/\(made.id)/transcript"))
                await discard("transcriptions/\(made.id)")
                await discard("files/\(place.id)")
                return try Self.sonioxWords(result)
            } catch { await discard("files/\(place.id)"); throw error }
        }
    }

    /// Asks every few seconds until the work is done.
    private func finished(_ path: String, done: String) async throws -> Data {
        struct State: Decodable { let status: String }
        for turn in 0..<2_400 {
            try await Task.sleep(for: .seconds(turn < 10 ? 1 : 3))
            let data = try await send(try request(path))
            let state = try JSONDecoder().decode(State.self, from: data).status
            if state == done { return data }
            if state == "error" { throw AppError(tr("\(service.name) says: \(Self.reason(data))")) }
        }
        throw AppError(tr("\(service.name) took too long."))
    }

    /// Nothing of a recording needs to stay with the provider once the text is here.
    private func discard(_ path: String) async {
        do { _ = try await send(try request(path, method: "DELETE")) } catch { PlaudLog.write("\(service.rawValue) kept a copy: \(error.localizedDescription)") }
    }

    // MARK: Providers with a size limit, like OpenAI

    /// These only take small files, and not all say when something was said. So the recording is cut at quiet moments and each part keeps its place.
    private func inParts(_ file: URL, _ languages: [String], _ report: @escaping Report) async throws -> [Transcript.Word] {
        let timed = speechModel.contains("whisper") || speechModel.contains("diarize")
        let folder = URL.temporaryDirectory.appending(path: "parts-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        report(.preparing)
        // Speakers are only numbered the same way within one part, so parts are long when the provider tells them apart.
        let parts = try await Task.detached { try AudioParts.cut(file, into: folder, shortest: timed ? 1_100 : 20, longest: timed ? 1_200 : 30) }.value
        guard !parts.isEmpty else { return [] }
        report(.listening(parts.count > 1 ? 0 : nil))
        var made = [[Transcript.Word]](repeating: [], count: parts.count), done = 0
        try await withThrowingTaskGroup(of: (Int, [Transcript.Word]).self) { group in
            var next = 0
            func add() { let index = next; next += 1; group.addTask { (index, try await part(parts[index], languages)) } }
            while next < min(4, parts.count) { add() }
            while let (index, words) = try await group.next() {
                made[index] = words
                done += 1
                if parts.count > 1 { report(.listening(Double(done) / Double(parts.count))) }
                if next < parts.count { add() }
            }
        }
        return made.flatMap { $0 }
    }

    private func part(_ part: AudioParts.Part, _ languages: [String]) async throws -> [Transcript.Word] {
        var fields = [("model", speechModel)]
        if speechModel.contains("diarize") { fields += [("response_format", "diarized_json"), ("chunking_strategy", "auto")] }
        else { fields.append(("response_format", speechModel.contains("whisper") ? "verbose_json" : "json")) }
        if speechModel.hasPrefix("gpt-transcribe") { fields += languages.map { ("languages[]", $0) } } else if languages.count == 1 { fields.append(("language", speechModel.contains("whisper") ? SpokenLanguages.whisper(languages[0]) : languages[0])) }
        return try Self.openWords(try await upload("audio/transcriptions", fields, part.file), start: part.start, duration: part.duration)
    }

    // MARK: Forms

    private func upload(_ path: String, _ fields: [(String, String)], _ file: URL, field: String = "file", sent: (@Sendable (Double) -> Void)? = nil) async throws -> Data {
        let boundary = UUID().uuidString
        var request = try request(path, method: "POST")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        for (name, value) in fields { body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)) }
        // A neutral file name, so nothing about the recording is sent but its sound.
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"; filename=\"audio.\(file.pathExtension)\"\r\nContent-Type: \(Self.type(of: file))\r\n\r\n".utf8))
        body.append(try Data(contentsOf: file))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return try await send(request, body: body, sent: sent)
    }

    private static func type(of file: URL) -> String {
        file.pathExtension.lowercased() == "ogg" ? "audio/ogg" : UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    // MARK: Reading the answers

    /// OpenAI, Groq, Mistral and servers like them. Times count from the start of the part.
    static func openWords(_ data: Data, start: Double, duration: Double) throws -> [Transcript.Word] {
        struct Reply: Decodable { struct Part: Decodable { let start, end: Double; let text: String; let speaker, speaker_id: String? }; let text: String?; let segments: [Part]? }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        if let parts = reply.segments, !parts.isEmpty { return parts.map { Transcript.Word(text: $0.text, start: start + $0.start, end: start + $0.end, speaker: $0.speaker ?? $0.speaker_id) } }
        guard let text = reply.text, !text.isEmpty else { return [] }
        return [Transcript.Word(text: text, start: start, end: start + duration)]
    }

    static func elevenWords(_ data: Data) throws -> [Transcript.Word] {
        struct Reply: Decodable { struct Word: Decodable { let text, type: String; let start, end: Double?; let speaker_id: String? }; let words: [Word] }
        return try JSONDecoder().decode(Reply.self, from: data).words.compactMap { word in
            guard word.type == "word", let start = word.start, let end = word.end else { return nil }
            return Transcript.Word(text: word.text, start: start, end: end, speaker: word.speaker_id)
        }
    }

    static func deepgramWords(_ data: Data) throws -> [Transcript.Word] {
        struct Word: Decodable { let word: String; let punctuated_word: String?; let start, end: Double; let speaker: Int? }
        struct Reply: Decodable { struct Results: Decodable { struct Channel: Decodable { struct Choice: Decodable { let words: [Word]? }; let alternatives: [Choice] }; let channels: [Channel] }; let results: Results }
        return (try JSONDecoder().decode(Reply.self, from: data).results.channels.first?.alternatives.first?.words ?? [])
            .map { Transcript.Word(text: $0.punctuated_word ?? $0.word, start: $0.start, end: $0.end, speaker: $0.speaker.map(String.init)) }
    }

    static func grokWords(_ data: Data) throws -> [Transcript.Word] {
        struct Reply: Decodable { struct Word: Decodable { let text: String; let start, end: Double; let speaker: Int? }; let words: [Word]? }
        return (try JSONDecoder().decode(Reply.self, from: data).words ?? []).map { Transcript.Word(text: $0.text, start: $0.start, end: $0.end, speaker: $0.speaker.map(String.init)) }
    }

    static func assemblyWords(_ data: Data) throws -> [Transcript.Word] {
        struct Reply: Decodable { struct Word: Decodable { let text: String; let start, end: Double; let speaker: String? }; let words: [Word]? }
        return (try JSONDecoder().decode(Reply.self, from: data).words ?? []).map { Transcript.Word(text: $0.text, start: $0.start / 1_000, end: $0.end / 1_000, speaker: $0.speaker) }
    }

    static func gladiaWords(_ data: Data) throws -> [Transcript.Word] {
        struct Line: Decodable { let text: String; let start, end: Double; let speaker: Int? }
        struct Reply: Decodable { struct Result: Decodable { struct Script: Decodable { let utterances: [Line] }; let transcription: Script }; let result: Result }
        return try JSONDecoder().decode(Reply.self, from: data).result.transcription.utterances.map { Transcript.Word(text: $0.text, start: $0.start, end: $0.end, speaker: $0.speaker.map(String.init)) }
    }

    /// The pieces here are parts of words. A piece that starts with a space starts a new word.
    static func sonioxWords(_ data: Data) throws -> [Transcript.Word] {
        struct Token: Decodable {
            let text: String, start, end: Double?, speaker: String?
            enum Keys: String, CodingKey { case text, start_ms, end_ms, speaker }
            init(from decoder: Decoder) throws {
                let all = try decoder.container(keyedBy: Keys.self)
                text = try all.decode(String.self, forKey: .text)
                start = try all.decodeIfPresent(Double.self, forKey: .start_ms); end = try all.decodeIfPresent(Double.self, forKey: .end_ms)
                speaker = (try? all.decodeIfPresent(String.self, forKey: .speaker)) ?? (try? all.decodeIfPresent(Int.self, forKey: .speaker)).map(String.init)
            }
        }
        struct Reply: Decodable { let tokens: [Token] }
        var out: [Transcript.Word] = []
        for token in try JSONDecoder().decode(Reply.self, from: data).tokens {
            let start = token.start.map { $0 / 1_000 } ?? out.last?.end ?? 0, end = token.end.map { $0 / 1_000 } ?? start
            if var last = out.last, token.text.first?.isWhitespace == false, last.speaker == token.speaker {
                last.text += token.text; last.end = end
                out[out.count - 1] = last
            } else { out.append(Transcript.Word(text: token.text, start: start, end: end, speaker: token.speaker)) }
        }
        return out
    }
}
