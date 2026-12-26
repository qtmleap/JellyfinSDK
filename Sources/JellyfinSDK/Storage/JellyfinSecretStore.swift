import Foundation
import QuantumLeapKeychain

/// Where access tokens are kept.
public protocol JellyfinSecretStore: Sendable {
    /// `nil` only when there is certainly no value.
    func string(forKey key: String) throws -> String?
    func set(_ value: String, forKey key: String) throws
    /// Removing a missing value succeeds.
    func remove(_ key: String) throws
    /// Removes the value and confirms that it is gone.
    /// - Throws: `JellyfinStorageError.credentialsNotErased` whenever that is not certain.
    func erase(_ key: String) throws
}

public extension JellyfinSecretStore {
    func erase(_ key: String) throws {
        // The Keychain's own errors are not meant for users.
        let isGone = try? { try remove(key); return try string(forKey: key) == nil }()
        guard isGone == true else { throw JellyfinStorageError.credentialsNotErased }
    }
}

public enum JellyfinStorageError: Error, Sendable, Equatable, LocalizedError {
    case credentialsNotSaved
    /// A token may still be in the Keychain. The account is still stored, so removing it can be repeated.
    case credentialsNotErased
    case accountNotFound
    /// Several stored accounts, unreadable ones included, have the same user ID.
    case ambiguousUserId

    public var errorDescription: String? {
        switch self {
            case .credentialsNotSaved: "The login could not be saved on this device."
            case .credentialsNotErased: "The login could not be removed from this device."
            case .accountNotFound, .ambiguousUserId: "The account could not be found."
        }
    }
}

/// Keeps tokens in the Keychain.
///
/// `service` and `accessibility` must be the ones the app already uses. Otherwise its existing logins are not found, or
/// change their protection.
public struct SecureKeychainSecretStore: JellyfinSecretStore {
    private let keychain: SecureKeychain

    public init(service: String, accessibility: SecureKeychain.Accessibility, accessGroup: String? = nil) {
        keychain = SecureKeychain(
            service: service,
            accessibility: accessibility,
            accessGroup: accessGroup,
            synchronizable: false,
        )
    }

    public static let kotatsu = SecureKeychainSecretStore(
        service: "app.jellyfin.tvos.credentials", accessibility: .afterFirstUnlock,
    )
    public static let musicfin = SecureKeychainSecretStore(
        service: "jp.qleap.musicfin", accessibility: .afterFirstUnlock,
    )
    public static let shiori = SecureKeychainSecretStore(
        service: "jp.qleap.shiori.keychain", accessibility: .afterFirstUnlockThisDeviceOnly,
    )

    public func string(forKey key: String) throws -> String? {
        try keychain.string(forKey: key)
    }

    public func set(_ value: String, forKey key: String) throws {
        try keychain.set(value, forKey: key)
    }

    public func remove(_ key: String) throws {
        try keychain.remove(key)
    }
}
