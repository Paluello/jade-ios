import Foundation
import JellyfinKit
#if canImport(Security)
import Security
#endif

/// Where secrets live. The app uses `KeychainSecretStore`; tests use `InMemorySecretStore`.
public protocol SecretStore: Sendable {
    func read(_ key: String) throws -> Data?
    func write(_ data: Data, for key: String) throws
    func delete(_ key: String) throws
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    public init() {}

    public func read(_ key: String) throws -> Data? { lock.withLock { values[key] } }
    public func write(_ data: Data, for key: String) throws { lock.withLock { values[key] = data } }
    public func delete(_ key: String) throws { _ = lock.withLock { values.removeValue(forKey: key) } }
}

#if canImport(Security)
public struct KeychainError: LocalizedError, Equatable {
    public let status: OSStatus
    public var errorDescription: String? {
        let detail = SecCopyErrorMessageString(status, nil) as String? ?? String(localized: "errore sconosciuto")
        return String(localized: "Portachiavi non disponibile (\(status): \(detail)).")
    }
}

/// Generic-password Keychain items, readable after first unlock so background work can use them.
public struct KeychainSecretStore: SecretStore {
    let service: String

    public init(service: String = "me.paluello.jade") {
        self.service = service
    }

    private func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }

    public func read(_ key: String) throws -> Data? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return item as? Data
    }

    public func write(_ data: Data, for key: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        let status = SecItemUpdate(query(key) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let add = query(key).merging(attributes) { $1 }
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    public func delete(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
#endif

/// Saves the current Jellyfin session as JSON in a `SecretStore`.
public struct SessionStore: Sendable {
    public static let key = "jellyfin.session"
    let secrets: SecretStore

    public init(secrets: SecretStore) {
        self.secrets = secrets
    }

    public func save(_ session: JellyfinSession) throws {
        try secrets.write(try JSONEncoder().encode(session), for: Self.key)
    }

    /// Unreadable data, or a Keychain that refuses to answer, counts as "signed out":
    /// the person lands on the login screen instead of an error they can't fix.
    public func load() throws -> JellyfinSession? {
        guard let data = try? secrets.read(Self.key) else { return nil }
        return try? JSONDecoder().decode(JellyfinSession.self, from: data)
    }

    public func clear() throws {
        try secrets.delete(Self.key)
    }
}
