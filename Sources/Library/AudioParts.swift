import AVFoundation

/// Cuts a recording into parts at quiet moments, so no word is split.
struct AudioParts {
    struct Part: Sendable { let file: URL; let start, duration: Double }
    static let rate = 16_000

    private let file: AVAudioFile
    private let converter: AVAudioConverter
    private let format: AVAudioFormat
    private var waiting: [Float] = []
    private var position = 0
    private var ended = false

    init(_ url: URL) throws {
        file = try AVAudioFile(forReading: url)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Self.rate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: format) else { throw CocoaError(.fileReadCorruptFile) }
        self.format = format
        self.converter = converter
    }

    /// How much of the recording has been read, from 0 to 1.
    var done: Double { file.length > 0 ? Double(file.framePosition) / Double(file.length) : 1 }

    /// The next part in one channel at 16 kHz, or nil at the end. Lengths are in seconds.
    mutating func next(shortest: Double, longest: Double) throws -> (start: Double, sound: [Float])? {
        let most = Int(longest * Double(Self.rate)), least = Int(shortest * Double(Self.rate))
        while !ended, waiting.count < most { try read() }
        guard !waiting.isEmpty else { return nil }
        let length = waiting.count <= most && ended ? waiting.count : Self.quietest(waiting, from: least, to: min(most, waiting.count))
        defer { waiting.removeFirst(length); position += length }
        return (Double(position) / Double(Self.rate), Array(waiting[..<length]))
    }

    /// The middle of the quietest third of a second.
    static func quietest(_ sound: [Float], from: Int, to: Int) -> Int {
        let width = rate / 3, step = rate / 10
        guard to - from > width else { return to }
        var best = to, least = Float.infinity
        for start in stride(from: from, through: to - width, by: step) {
            var loudness: Float = 0
            for index in stride(from: start, to: start + width, by: 4) { loudness += sound[index] * sound[index] }
            if loudness < least { least = loudness; best = start + width / 2 }
        }
        return best
    }

    private mutating func read() throws {
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else { throw CocoaError(.fileReadCorruptFile) }
        let file = file
        var problem: Error?, failure: NSError?
        let status = converter.convert(to: output, error: &failure) { count, state in
            guard file.framePosition < file.length, let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: max(count, 4_096)) else { state.pointee = .endOfStream; return nil }
            do { try file.read(into: input) } catch { problem = error; state.pointee = .endOfStream; return nil }
            state.pointee = input.frameLength > 0 ? .haveData : .endOfStream
            return input.frameLength > 0 ? input : nil
        }
        if let error = problem ?? failure { throw error }
        if let data = output.floatChannelData, output.frameLength > 0 { waiting.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(output.frameLength))) }
        if status == .endOfStream || output.frameLength == 0 { ended = true }
    }

    /// Writes every part as a small sound file.
    static func cut(_ url: URL, into folder: URL, shortest: Double, longest: Double) throws -> [Part] {
        var source = try AudioParts(url), parts: [Part] = []
        while let (start, sound) = try source.next(shortest: shortest, longest: longest) {
            let target = folder.appending(path: "\(parts.count).m4a")
            try write(sound, to: target, format: source.format)
            parts.append(Part(file: target, start: start, duration: Double(sound.count) / Double(rate)))
        }
        return parts
    }

    private static func write(_ sound: [Float], to url: URL, format: AVAudioFormat) throws {
        // The file is only complete once this has been released.
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000])
        for start in stride(from: 0, to: sound.count, by: 65_536) {
            let count = min(65_536, sound.count - start)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let target = buffer.floatChannelData else { throw CocoaError(.fileWriteUnknown) }
            sound.withUnsafeBufferPointer { target[0].update(from: $0.baseAddress! + start, count: count) }
            buffer.frameLength = AVAudioFrameCount(count)
            try file.write(from: buffer)
        }
    }
}
