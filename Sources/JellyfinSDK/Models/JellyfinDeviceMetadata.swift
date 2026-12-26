import Foundation

/// How the app introduces itself. Jellyfin lists it in the dashboard and ties each login to `deviceId`.
public protocol JellyfinDeviceMetadataProvider: Sendable {
    var clientName: String { get }
    var clientVersion: String { get }
    var deviceName: String { get }
    /// Must stay the same between launches.
    var deviceId: String { get }
}

public struct DefaultJellyfinDeviceMetadataProvider: JellyfinDeviceMetadataProvider, Equatable {
    public let clientName: String
    public let clientVersion: String
    public let deviceName: String
    public let deviceId: String

    /// Reads the device ID stored under `deviceIdKey`, or creates and stores one.
    ///
    /// Blank values are replaced, because the server refuses to sign in a client that leaves one out.
    /// - Parameter deviceIdKey: The key the app already uses, so that existing logins keep their device.
    public init(
        clientName: String,
        deviceIdKey: String,
        clientVersion: String? = nil,
        deviceName: String? = nil,
        defaults: UserDefaults = .standard,
    ) {
        self.clientName = clientName.nonEmpty ?? Self.bundleValue("CFBundleName") ?? "Jellyfin Client"
        self.clientVersion = clientVersion.nonEmpty ?? Self.bundleValue("CFBundleShortVersionString") ?? "1.0.0"
        self.deviceName = deviceName.nonEmpty ?? Self.hardwareName
        if let stored = defaults.string(forKey: deviceIdKey).nonEmpty {
            deviceId = stored
        } else {
            deviceId = UUID().uuidString
            defaults.set(deviceId, forKey: deviceIdKey)
        }
    }

    private static func bundleValue(_ key: String) -> String? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).nonEmpty
    }

    /// The kind of device, not the name its owner gave it, which would be personal data.
    private static var hardwareName: String {
        #if os(tvOS)
        return "Apple TV"
        #elseif os(macOS)
        return "Mac"
        #else
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8) ?? "" }
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine
        return model.hasPrefix("iPad") ? "iPad" : "iPhone"
        #endif
    }
}

extension JellyfinDeviceMetadataProvider {
    func authorizationHeader(accessToken: String?) -> String {
        var parts = [
            ("Client", clientName), ("Device", deviceName), ("DeviceId", deviceId), ("Version", clientVersion),
        ]
        if let accessToken = accessToken.nonEmpty { parts.append(("Token", accessToken)) }
        return "MediaBrowser " + parts.map { #"\#($0)="\#(Self.escaped($1))""# }.joined(separator: ", ")
    }

    var userAgent: String {
        "\(Self.productToken(clientName) ?? "JellyfinSDK")/\(Self.productToken(clientVersion) ?? "1.0.0")"
    }

    /// The server URL-decodes the values, so any text survives when everything but RFC 3986's unreserved characters is
    /// percent-encoded.
    private static func escaped(_ value: String) -> String {
        value.utf8.map { byte in
            unreservedBytes.contains(byte) ? String(UnicodeScalar(byte)) : String(format: "%%%02X", byte)
        }.joined()
    }

    /// A `token` of RFC 9110, the only thing allowed on either side of the slash. Nobody decodes this header, so other
    /// characters become hyphens. `nil` when nothing is left.
    private static func productToken(_ value: String) -> String? {
        let words = value.split { !($0.isASCII && tokenCharacters.contains($0)) }
        return words.isEmpty ? nil : words.joined(separator: "-")
    }
}

private let alphanumerics = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
private let unreservedBytes = Set((alphanumerics + "-._~").utf8)
private let tokenCharacters = Set(alphanumerics + "!#$%&'*+-.^_`|~")
