import Foundation

/// Where the app keeps its files. A Mac shares this folder between apps, so there it gets one of its own.
enum AppFolder {
    static let url: URL = {
        #if os(macOS)
        let url = URL.applicationSupportDirectory.appending(path: "LocalPlaud", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
        #else
        return URL.applicationSupportDirectory
        #endif
    }()
}

/// A plain text log of the connection, for finding out why a real recorder doesn't answer. It holds no keys.
enum PlaudLog {
    static let url = AppFolder.url.appending(path: "connection-log.txt")

    static func write(_ line: String) {
        let data = Data("\(Date.now.formatted(.iso8601))  \(line)\n".utf8)
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 1_000_000 { try? FileManager.default.removeItem(at: url) }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
        }
    }
}
