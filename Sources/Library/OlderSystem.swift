import Foundation

/// Liquid Glass exists from iOS 26. Older versions get Apple's plain blurred material in the same shapes.
enum OlderSystem {
    /// Lets a debug build look and behave like one on an older iPhone, because older simulators may not be installed.
    static let isImitated: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["OLDER_SYSTEM"] != nil
        #else
        false
        #endif
    }()
}
