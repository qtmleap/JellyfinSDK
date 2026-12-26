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
    /// - Parameter deviceIdKey: The key the app already uses, so that existing logins keep their device.
    public init(
        clientName: String,
        deviceIdKey: String,
        clientVersion: String? = nil,
        deviceName: String? = nil,
        defaults: UserDefaults = .standard,
    ) {
        self.clientName = clientName
        self.clientVersion = clientVersion ?? Self.bundleVersion
        self.deviceName = deviceName ?? Self.hardwareName
        if let stored = defaults.string(forKey: deviceIdKey).nonEmpty {
            deviceId = stored
        } else {
            deviceId = UUID().uuidString
            defaults.set(deviceId, forKey: deviceIdKey)
        }
    }

    private static var bundleVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).nonEmpty ?? "1.0.0"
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
        "\(Self.escaped(clientName))/\(Self.escaped(clientVersion))"
    }

    /// The server URL-decodes the values, so quotes, line breaks and non-ASCII names survive when percent-encoded.
    private static func escaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: headerCharacters) ?? ""
    }
}

private let headerCharacters: CharacterSet = {
    let printable = CharacterSet(charactersIn: Unicode.Scalar(0x20 as UInt8) ... Unicode.Scalar(0x7E as UInt8))
    return printable.subtracting(CharacterSet(charactersIn: "\"%+,\\"))
}()
