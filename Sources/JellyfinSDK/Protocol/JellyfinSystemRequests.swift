import Alamofire
import Foundation

/// The endpoints behind the server methods of `JellyfinClient`.
enum JellyfinSystemRequests {
    /// Answers with the product name, as JSON or as plain text.
    struct SystemPing: JellyfinRequestType {
        typealias ResponseType = Data
        let path = "/System/Ping"
        let method = HTTPMethod.get
        let requiresAuth = false
    }

    struct GetSystemInfo: JellyfinRequestType {
        typealias ResponseType = SystemInfoDTO
        let path = "/System/Info"
        let method = HTTPMethod.get
    }

    /// Only in servers newer than 12.4. There it replaces `GetUtcTime`, which becomes obsolete.
    struct GetSystemTime: JellyfinRequestType {
        typealias ResponseType = SystemTimeDTO
        let path = "/System/Time"
        let method = HTTPMethod.get
    }

    /// The clock of every server that does not have `GetSystemTime` yet.
    struct GetUtcTime: JellyfinRequestType {
        typealias ResponseType = SystemTimeDTO
        let path = "/GetUtcTime"
        let method = HTTPMethod.get
    }
}

/// What a server tells its signed-in users about itself.
public struct SystemInfoDTO: Codable, Sendable, Equatable {
    public var id: String?
    public var serverName: String?
    public var version: String?
    public var productName: String?
    public var localAddress: String?
    public var startupWizardCompleted: Bool?
    public var hasPendingRestart: Bool?
    public var supportsLibraryMonitor: Bool?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case id = "Id"
        case serverName = "ServerName"
        case version = "Version"
        case productName = "ProductName"
        case localAddress = "LocalAddress"
        case startupWizardCompleted = "StartupWizardCompleted"
        case hasPendingRestart = "HasPendingRestart"
        case supportsLibraryMonitor = "SupportsLibraryMonitor"
    }
}

/// The server's clock when it received a request and when it answered.
public struct SystemTimeDTO: Decodable, Sendable, Equatable {
    public let receiveTime: Date
    public let respondTime: Date

    /// The server's time in UTC. It never reports its local time.
    public var utcTime: Date {
        respondTime
    }

    public init(receiveTime: Date, respondTime: Date) {
        self.receiveTime = receiveTime
        self.respondTime = respondTime
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        receiveTime = try container.decodeIfPresent(Date.self, forKey: .receiveTime)
            ?? container.decode(Date.self, forKey: .requestReceptionTime)
        respondTime = try container.decodeIfPresent(Date.self, forKey: .respondTime)
            ?? container.decode(Date.self, forKey: .responseTransmissionTime)
    }

    private enum CodingKeys: String, CodingKey {
        case receiveTime = "ReceiveTime"
        case respondTime = "RespondTime"
        case requestReceptionTime = "RequestReceptionTime"
        case responseTransmissionTime = "ResponseTransmissionTime"
    }
}

public extension JellyfinClient {
    /// Checks that the server answers. Needs no login.
    /// - Returns: The name of the server software, such as `Jellyfin Server`.
    @discardableResult
    func ping() async throws -> String {
        let answer = try await send(JellyfinSystemRequests.SystemPing())
        let text = (try? JSONDecoder().decode(String.self, from: answer)) ?? String(bytes: answer, encoding: .utf8)
        return (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func systemInfo() async throws -> SystemInfoDTO {
        try await send(JellyfinSystemRequests.GetSystemInfo())
    }

    /// The server's clock.
    ///
    /// Do not measure the latency around this call: servers up to 12.4 lack the first route it tries, so there it takes two
    /// round trips.
    /// - Throws: `JellyfinAPIError.cancelled` when the login changes between those two.
    func systemTime() async throws -> SystemTimeDTO {
        // Another login may be on another server, whose clock is not the one that was asked for.
        let session = session
        do {
            return try await send(JellyfinSystemRequests.GetSystemTime(), as: session)
        } catch JellyfinAPIError.notFound {
            guard sessionEpoch == session.epoch else { throw JellyfinAPIError.cancelled }
            return try await send(JellyfinSystemRequests.GetUtcTime(), as: session)
        }
    }
}
