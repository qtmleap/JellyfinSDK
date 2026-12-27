import Foundation

/// Recognizes a server that answers over plain HTTP only to send its visitors to HTTPS.
enum JellyfinHTTPSUpgrade {
    /// The base URL that `response` redirects to, or `nil` when it is anything but a redirect from HTTP to HTTPS on the same
    /// host. The port and the base path may change.
    /// - Parameter endpoint: The path that was requested below `serverURL`.
    static func serverURL(from serverURL: URL, endpoint: String, response: HTTPURLResponse) -> URL? {
        guard [301, 302, 307, 308].contains(response.statusCode),
              let origin = ServerScope(url: serverURL), origin.scheme == "http",
              let location = response.value(forHTTPHeaderField: "Location"),
              let target = URL(string: location, relativeTo: response.url ?? serverURL)?.absoluteURL,
              var components = URLComponents(url: target, resolvingAgainstBaseURL: false)
        else { return nil }
        // Some proxies send every visitor to their front page. The server is then below the path that was typed.
        let path = components.percentEncodedPath
        components.percentEncodedPath = path.hasSuffix(endpoint) ? String(path.dropLast(endpoint.count)) : origin.basePath
        // Also rejects user names, passwords and unsafe paths.
        guard ServerScope.isSafePath(path),
              let secureURL = components.url.flatMap({ try? JellyfinServerURL.normalizedURL(from: $0) }),
              let destination = ServerScope(url: secureURL), destination.scheme == "https", destination.host == origin.host
        else { return nil }
        return secureURL
    }
}
