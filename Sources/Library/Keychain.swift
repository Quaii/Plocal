import Foundation
import Security

enum Keychain {
    private static func query(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.plaud.app", kSecAttrAccount: name] }

    static func load(_ name: String) -> Data? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query(name).merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        return status == errSecSuccess ? found as? Data : nil
    }

    /// Readable while the iPhone is locked, so the recorder can connect in the background. Never leaves this iPhone.
    static func save(_ data: Data, as name: String) throws {
        let values: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query(name) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query(name).merging(values) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw AppError(tr("The Keychain didn't accept the key (\(status)).")) }
    }

    static func remove(_ name: String) { SecItemDelete(query(name) as CFDictionary) }
}
