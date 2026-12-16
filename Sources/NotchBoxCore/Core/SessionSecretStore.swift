import Foundation

/// Session-only in-memory secret store.
/// Does NOT use macOS Keychain and NEVER writes secrets to disk.
/// All secrets exist only in process memory and are cleared when NotchBox exits.
public enum SessionSecretStore {
    private static let lock = NSLock()
    private static var storage: [String: String] = [:]

    @discardableResult
    public static func save(namespace: String, key: String, secret: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        storage[compoundKey(namespace: namespace, key: key)] = secret
        return true
    }

    public static func read(namespace: String, key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[compoundKey(namespace: namespace, key: key)]
    }

    public static func delete(namespace: String, key: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: compoundKey(namespace: namespace, key: key))
    }

    public static func clearAll(namespace: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if let namespace {
            let prefix = "\(namespace)::"
            storage = storage.filter { !$0.key.hasPrefix(prefix) }
        } else {
            storage.removeAll()
        }
    }

    private static func compoundKey(namespace: String, key: String) -> String {
        "\(namespace)::\(key)"
    }
}
