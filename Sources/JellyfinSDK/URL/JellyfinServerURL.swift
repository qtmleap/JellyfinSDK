import Foundation

/// Turns what a person types or pastes as a server address into base URLs.
public enum JellyfinServerURL {
    /// Base URLs worth trying, in order.
    ///
    /// An explicit scheme is kept as it is. Without one, only `https` is tried for public hosts, whatever the port, so that
    /// a password can never end up on the internet in plain text. For local hosts, where TLS is unusual, `http` follows;
    /// use it only when `https` could not connect.
    /// - Throws: `JellyfinAPIError.invalidServerURL`
    public static func candidateURLs(for rawInput: String) throws -> [URL] {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = input.prefix { $0 != "?" && $0 != "#" }
        if address.contains("://") { return try [baseURL(from: input)] }

        let secure = try baseURL(from: "https://" + input)
        guard var components = URLComponents(url: secure, resolvingAgainstBaseURL: false),
              isLocalOrPrivateHost(components.host ?? "")
        else { return [secure] }
        components.scheme = "http"
        return [secure] + (components.url.map { [$0] } ?? [])
    }

    /// The address that would be tried first, for display while typing.
    public static func previewDestination(for rawInput: String) -> URL? {
        try? candidateURLs(for: rawInput).first
    }

    /// Validates a complete URL and reduces it to the server's base URL.
    /// - Throws: `JellyfinAPIError.invalidServerURL`
    public static func normalizedURL(from url: URL) throws -> URL {
        try baseURL(from: url.absoluteString)
    }

    // MARK: - Parsing

    private static func baseURL(from string: String) throws -> URL {
        // `URLComponents` would silently encode spaces.
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        guard string.rangeOfCharacter(from: forbidden) == nil,
              // The query and fragment ("/web/#/home") belong to the web client's page.
              var components = URLComponents(string: String(string.prefix { $0 != "?" && $0 != "#" })),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.user == nil, components.password == nil,
              let host = components.encodedHost?.lowercased(), isValidHost(host),
              hasValidPort(string, parsed: components.port),
              ServerScope.isSafePath(components.percentEncodedPath)
        else { throw JellyfinAPIError.invalidServerURL }
        components.scheme = scheme
        components.encodedHost = host
        components.percentEncodedPath = strippingWebClient(components.percentEncodedPath)
        guard let url = components.url else { throw JellyfinAPIError.invalidServerURL }
        return url
    }

    /// Rejects empty labels and escapes. `URLComponents` has already checked the characters and converted international
    /// names to Punycode.
    private static func isValidHost(_ host: String) -> Bool {
        if host.hasPrefix("[") { return isIPv6(unbracketed(host)) }
        guard !host.contains("%") else { return false }
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        return name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.hasPrefix("-") && !label.hasSuffix("-") && label.contains { $0.isLetter || $0.isNumber }
        }
    }

    /// `URLComponents` accepts any integer and reads "host:" as "no port". The latter also catches input that looks like a
    /// scheme, such as "javascript:".
    private static func hasValidPort(_ string: String, parsed port: Int?) -> Bool {
        if let port { return (1 ... 65535).contains(port) }
        guard let start = string.range(of: "://")?.upperBound else { return false }
        return !string[start...].prefix { !"/?#".contains($0) }.hasSuffix(":")
    }

    /// Drops the page of the bundled web client but keeps a reverse proxy's path: "/jellyfin/web/index.html" becomes
    /// "/jellyfin".
    private static func strippingWebClient(_ path: String) -> String {
        let trimmed = ServerScope.trimmedBasePath(path)
        for suffix in ["/web/index.html", "/web"] where trimmed.lowercased().hasSuffix(suffix) {
            return ServerScope.trimmedBasePath(String(trimmed.dropLast(suffix.count)))
        }
        return trimmed
    }

    // MARK: - Local Hosts

    /// Whether `host` can only be reached from the local network, a VPN or this device: a private, loopback, link-local or
    /// carrier-grade NAT (Tailscale) address, a name without a dot, or a name below a local-only domain.
    public static func isLocalOrPrivateHost(_ host: String) -> Bool {
        var name = unbracketed(host.lowercased())
        if name.hasSuffix(".") { name.removeLast() }
        if let address = ipv4Bytes(name) { return isLocalIPv4(address) }
        if name.contains(":") { return ipv6Bytes(name).map(isLocalIPv6) ?? false }

        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        // "134744072" and "0x8.8.8.8" are other spellings of public IPv4 addresses.
        guard let last = labels.last, !last.isEmpty, !isNumeric(last) else { return false }
        if labels.count == 1 { return true }
        return [".local", ".lan", ".home", ".home.arpa", ".internal"].contains(where: name.hasSuffix)
    }

    private static func isNumeric(_ label: Substring) -> Bool {
        label.allSatisfy(\.isNumber) || (label.hasPrefix("0x") && label.dropFirst(2).allSatisfy(\.isHexDigit))
    }

    private static func isLocalIPv4(_ bytes: [UInt8]) -> Bool {
        switch (bytes[0], bytes[1]) {
            case (10, _), (127, _), (192, 168), (169, 254), (172, 16 ... 31), (100, 64 ... 127): true
            default: false
        }
    }

    private static func isLocalIPv6(_ bytes: [UInt8]) -> Bool {
        let isMappedIPv4 = bytes[0 ..< 10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
        if isMappedIPv4 { return isLocalIPv4(Array(bytes[12...])) }
        let isLoopback = bytes[0 ..< 15].allSatisfy { $0 == 0 } && bytes[15] == 1
        let isLinkLocal = bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80
        let isUniqueLocal = bytes[0] & 0xFE == 0xFC
        return isLoopback || isLinkLocal || isUniqueLocal
    }

    private static func isIPv6(_ host: String) -> Bool {
        ipv6Bytes(host) != nil
    }

    private static func ipv4Bytes(_ host: String) -> [UInt8]? {
        var address = in_addr()
        guard inet_pton(AF_INET, host, &address) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { Array($0) }
    }

    private static func ipv6Bytes(_ host: String) -> [UInt8]? {
        var address = in6_addr()
        // The zone ("fe80::1%en0") names a local interface and is not part of the address.
        guard inet_pton(AF_INET6, String(host.prefix { $0 != "%" }), &address) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { Array($0) }
    }

    private static func unbracketed(_ host: String) -> String {
        host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
    }
}
