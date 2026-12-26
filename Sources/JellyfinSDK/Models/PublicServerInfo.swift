import Foundation

/// What a server tells about itself without a login.
public struct PublicServerInfo: Codable, Sendable, Equatable {
    public let id: String
    public let serverName: String
    public let version: String?
    public let localAddress: String?
    public let startupWizardCompleted: Bool?
    /// "Jellyfin Server" for Jellyfin. Tells it apart from servers with a similar API.
    public let productName: String?

    public init(
        id: String,
        serverName: String,
        version: String? = nil,
        localAddress: String? = nil,
        startupWizardCompleted: Bool? = nil,
        productName: String? = nil,
    ) {
        self.id = id
        self.serverName = serverName
        self.version = version
        self.localAddress = localAddress
        self.startupWizardCompleted = startupWizardCompleted
        self.productName = productName
    }
}

/// Response of `GET /System/Info/Public`.
struct PublicServerInfoDTO: Decodable {
    let id: String?
    let serverName: String?
    let version: String?
    let localAddress: String?
    let startupWizardCompleted: Bool?
    let productName: String?

    private enum CodingKeys: String, CodingKey {
        case id = "Id"
        case serverName = "ServerName"
        case version = "Version"
        case localAddress = "LocalAddress"
        case startupWizardCompleted = "StartupWizardCompleted"
        case productName = "ProductName"
    }

    /// - Throws: `JellyfinAPIError.decodingError` without an ID, which every Jellyfin server has, even before its setup.
    func domain() throws -> PublicServerInfo {
        guard let id = id.nonEmpty else { throw JellyfinAPIError.decodingError(kind: "empty server ID") }
        return PublicServerInfo(
            id: id,
            serverName: serverName.nonEmpty ?? "Jellyfin",
            version: version.nonEmpty,
            localAddress: localAddress.nonEmpty,
            startupWizardCompleted: startupWizardCompleted,
            productName: productName.nonEmpty,
        )
    }
}

/// A server that answered at `serverURL`.
public struct DiscoveredServer: Sendable, Equatable {
    public let serverURL: URL
    public let info: PublicServerInfo
    public let quickConnectEnabled: Bool

    public init(serverURL: URL, info: PublicServerInfo, quickConnectEnabled: Bool) {
        self.serverURL = serverURL
        self.info = info
        self.quickConnectEnabled = quickConnectEnabled
    }
}

extension String {
    /// The value unless it is blank.
    var nonEmpty: String? {
        Optional(self).nonEmpty
    }
}

extension String? {
    /// The value unless it is missing or blank.
    var nonEmpty: String? {
        guard let self, !self.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return self
    }
}
