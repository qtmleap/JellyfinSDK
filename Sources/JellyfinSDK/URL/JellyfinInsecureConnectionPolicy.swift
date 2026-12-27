import Foundation

/// Whether signing in may use plain HTTP, which sends the password and the access token unencrypted.
///
/// Whatever the policy, a public host typed without a scheme is only tried over HTTPS, and a refused certificate never
/// leads to plain HTTP. App Transport Security applies as well; see the README.
public enum JellyfinInsecureConnectionPolicy: Sendable, Hashable, CaseIterable {
    /// An explicit `http://` address is used as typed, and a local host without a scheme may fall back to HTTP.
    case allowed
    /// Only for hosts in the local network or a VPN; see `JellyfinServerURL.isLocalOrPrivateHost(_:)`.
    case localNetworkOnly
    /// HTTPS only.
    case forbidden

    /// Whether credentials may be sent to `url`.
    public func permits(_ url: URL) -> Bool {
        guard let scope = ServerScope(url: url) else { return false }
        return switch self {
            case _ where scope.scheme == "https": true
            case .allowed: true
            case .localNetworkOnly: JellyfinServerURL.isLocalOrPrivateHost(scope.host)
            case .forbidden: false
        }
    }
}
