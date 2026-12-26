import Foundation

/// The sign-in steps a login screen needs. Nothing here stores or activates a login: the caller decides what happens
/// with the returned `AuthenticatedSession` (see `JellyfinAuthService.install(_:)`).
public protocol JellyfinAuthProvider: Sendable {
    /// Finds the server at a typed or pasted address.
    func discoverServer(rawInput: String) async throws -> DiscoveredServer

    func authenticate(
        serverURL: URL,
        serverInfo: PublicServerInfo?,
        username: String,
        password: String,
    ) async throws -> AuthenticatedSession

    func initiateQuickConnect(serverURL: URL) async throws -> QuickConnectSession

    /// Asks once whether the code was approved, and signs in when it was. Keep polling after an error only while its
    /// `JellyfinAPIError.isTransient` is true.
    func pollQuickConnect(
        _ session: QuickConnectSession,
        serverInfo: PublicServerInfo?,
    ) async throws -> QuickConnectPollStatus
}
