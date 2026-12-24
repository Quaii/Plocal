import Foundation

/// Tells a full device from other trouble, because iOS itself only says that a file couldn't be opened.
enum DiskSpace {
    /// What iOS can make available, or nil when it doesn't say.
    static var free: Int64? { try? AppFolder.url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage }
    static func has(_ bytes: Int64) -> Bool { free.map { $0 > bytes } ?? true }

    static var full: String { tr("There is no storage left on this \(ThisDevice.name). Free up some space, then try again. Recordings that aren't copied yet stay on the recorder.") }

    /// Plain words for a problem with saving. Nil when the error is about something else.
    static func explain(_ error: Error, free: Int64? = DiskSpace.free) -> String? {
        var all: [NSError] = [error as NSError], next = 0
        while next < all.count, all.count < 20 {
            let info = all[next].userInfo
            all += [info[NSUnderlyingErrorKey] as? NSError].compactMap { $0 } + (info[NSMultipleUnderlyingErrorsKey] as? [NSError] ?? [])
            next += 1
        }
        if all.contains(where: { ($0.domain == NSPOSIXErrorDomain && $0.code == Int(ENOSPC)) || ($0.domain == NSCocoaErrorDomain && $0.code == NSFileWriteOutOfSpaceError) }) { return full }
        // The library is a database. Every kind of trouble with it is reported as "The file default.store couldn't be opened".
        let isLibrary = all.contains { $0.domain == "NSSQLiteErrorDomain" || $0.userInfo["NSSQLiteErrorDomain"] != nil || "\($0.userInfo[NSFilePathErrorKey] ?? "")\($0.localizedDescription)".contains(".store") }
        guard isLibrary else { return nil }
        PlaudLog.write("library: \(all.map { "\($0.domain) \($0.code) \($0.userInfo["NSSQLiteErrorDomain"] ?? "")" }.joined(separator: ", ")), \(free.map { "\($0 / 1_000_000) MB free" } ?? "free space unknown")")
        if let free, free < 200_000_000 { return full }
        return tr("The library couldn't be saved. Close the app completely, open it again and try once more.")
    }
}
