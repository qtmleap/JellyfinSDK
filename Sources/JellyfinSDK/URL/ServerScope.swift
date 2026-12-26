import Foundation

/// The scheme, host, port and base path credentials may be sent to. The base path matches whole segments only, so `/jf`
/// contains `/jf/Items` but not `/jfx`.
public struct ServerScope: Sendable, Hashable {
    public let scheme: String
    public let host: String
    public let port: Int
    /// Percent-encoded, without a trailing slash; empty for a server at the root.
    public let basePath: String

    /// `nil` unless `url` is an HTTP(S) URL with a host.
    public init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(), !host.isEmpty
        else { return nil }
        self.scheme = scheme
        self.host = host
        port = components.port ?? Self.defaultPort(for: scheme)
        basePath = Self.trimmedBasePath(components.percentEncodedPath)
    }

    public func contains(_ url: URL?) -> Bool {
        guard let url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.user == nil, components.password == nil,
              components.scheme?.lowercased() == scheme,
              components.host?.lowercased() == host,
              (components.port ?? Self.defaultPort(for: scheme)) == port
        else { return false }
        let path = components.percentEncodedPath
        guard Self.isSafePath(path) else { return false }
        return basePath.isEmpty || path == basePath || path.hasPrefix(basePath + "/")
    }

    /// Canonical name of a server endpoint: lowercase scheme and host, the port unless it is the default one, and the
    /// percent-encoded base path without a trailing slash. User info, query and fragment are dropped.
    ///
    /// Part of the persisted `JellyfinAccount.accountKey`, so the result must stay what KotatsuCore's
    /// `Server.connectionKey` returns. That includes the doubled brackets around IPv6 hosts: `URLComponents.host` already
    /// has a pair. Treat it as an opaque key, not as a URL.
    public static func connectionKey(for url: URL) -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased()
        else { return url.absoluteString }
        var host = (components.host ?? "").lowercased()
        if host.contains(":") { host = "[\(host)]" }
        var key = "\(scheme)://\(host)"
        if let port = components.port, port != defaultPort(for: scheme) {
            key += ":\(port)"
        }
        return key + trimmedBasePath(components.percentEncodedPath)
    }

    /// Rejects backslashes and slashes hidden by percent-encoding, and every segment that decodes (once or twice) to a dot
    /// segment.
    static func isSafePath(_ percentEncodedPath: String) -> Bool {
        let lowercased = percentEncodedPath.lowercased()
        guard !["\\", "%5c", "%2f", "%252f", "%255c"].contains(where: lowercased.contains) else { return false }
        return percentEncodedPath.split(separator: "/").allSatisfy { segment in
            var decoded = String(segment)
            for _ in 0 ..< 2 {
                decoded = decoded.removingPercentEncoding ?? decoded
            }
            return decoded != "." && decoded != ".." && !decoded.contains("/") && !decoded.contains("\\")
        }
    }

    static func trimmedBasePath(_ path: String) -> String {
        var trimmed = path
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    private static func defaultPort(for scheme: String) -> Int {
        switch scheme {
            case "http": 80
            case "https": 443
            default: 0
        }
    }
}
