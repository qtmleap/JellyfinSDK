import Alamofire
import Foundation

/// Jellyfin's unit of time: 100 nanoseconds.
public enum JellyfinPlaybackTicks {
    public static let perSecond: Int64 = 10_000_000

    /// The nearest tick, for any input: players report NaN, infinite and negative times, and `Int64(_: Double)` crashes on
    /// what it cannot hold. Negative and non-finite times become 0, too large ones `Int64.max`.
    public static func ticks(fromSeconds seconds: TimeInterval) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        // `exactly:` is `nil` for 2^63 and above, infinity included.
        return Int64(exactly: (seconds * Double(perSecond)).rounded()) ?? .max
    }

    public static func seconds(fromTicks ticks: Int64) -> TimeInterval {
        TimeInterval(ticks) / TimeInterval(perSecond)
    }
}

public enum JellyfinPlayMethod: String, Codable, Sendable {
    case directPlay = "DirectPlay"
    case directStream = "DirectStream"
    case transcode = "Transcode"
}

public enum JellyfinRepeatMode: String, Codable, Sendable {
    case none = "RepeatNone"
    case all = "RepeatAll"
    case one = "RepeatOne"
}

public enum JellyfinPlaybackOrder: String, Codable, Sendable {
    case standard = "Default"
    case shuffle = "Shuffle"
}

/// The state of playback. Convert positions with `JellyfinPlaybackTicks`; negative ones become 0.
public struct PlaybackProgressPayload: Codable, Sendable, Equatable {
    public let itemId: String
    /// `nil` leaves the stored position alone. Send that, not 0, while the player does not know its position.
    public let positionTicks: Int64?
    public let playMethod: JellyfinPlayMethod
    /// From the server's playback info. It connects the reports to a transcoding job.
    public let playSessionId: String?
    public let mediaSourceId: String?
    public let liveStreamId: String?
    public let playlistItemId: String?
    public let audioStreamIndex: Int?
    /// `-1` when subtitles are off.
    public let subtitleStreamIndex: Int?
    public let isPaused: Bool
    public let isMuted: Bool
    public let canSeek: Bool
    /// 0 to 100.
    public let volumeLevel: Int?
    public let repeatMode: JellyfinRepeatMode
    public let playbackOrder: JellyfinPlaybackOrder

    public init(
        itemId: String,
        positionTicks: Int64?,
        playMethod: JellyfinPlayMethod,
        playSessionId: String? = nil,
        mediaSourceId: String? = nil,
        liveStreamId: String? = nil,
        playlistItemId: String? = nil,
        audioStreamIndex: Int? = nil,
        subtitleStreamIndex: Int? = nil,
        isPaused: Bool = false,
        isMuted: Bool = false,
        canSeek: Bool = true,
        volumeLevel: Int? = nil,
        repeatMode: JellyfinRepeatMode = .none,
        playbackOrder: JellyfinPlaybackOrder = .standard,
    ) {
        self.itemId = itemId
        self.positionTicks = positionTicks.map { max(0, $0) }
        self.playMethod = playMethod
        self.playSessionId = playSessionId
        self.mediaSourceId = mediaSourceId
        self.liveStreamId = liveStreamId
        self.playlistItemId = playlistItemId
        self.audioStreamIndex = audioStreamIndex
        self.subtitleStreamIndex = subtitleStreamIndex
        self.isPaused = isPaused
        self.isMuted = isMuted
        self.canSeek = canSeek
        self.volumeLevel = volumeLevel
        self.repeatMode = repeatMode
        self.playbackOrder = playbackOrder
    }

    private enum CodingKeys: String, CodingKey {
        case itemId = "ItemId"
        case positionTicks = "PositionTicks"
        case playMethod = "PlayMethod"
        case playSessionId = "PlaySessionId"
        case mediaSourceId = "MediaSourceId"
        case liveStreamId = "LiveStreamId"
        case playlistItemId = "PlaylistItemId"
        case audioStreamIndex = "AudioStreamIndex"
        case subtitleStreamIndex = "SubtitleStreamIndex"
        case isPaused = "IsPaused"
        case isMuted = "IsMuted"
        case canSeek = "CanSeek"
        case volumeLevel = "VolumeLevel"
        case repeatMode = "RepeatMode"
        case playbackOrder = "PlaybackOrder"
    }
}

/// The server expects the same of a start as of progress.
public typealias PlaybackStartPayload = PlaybackProgressPayload

public struct PlaybackStopPayload: Codable, Sendable, Equatable {
    public let itemId: String
    /// `nil` tells the server that the item was played to its end: it marks it as played and forgets the position.
    /// Negative values become 0.
    public let positionTicks: Int64?
    /// The server stops the transcoding job of this session.
    public let playSessionId: String?
    public let mediaSourceId: String?
    public let liveStreamId: String?
    public let playlistItemId: String?
    /// Playback broke off with an error. The server then leaves the stored position alone.
    public let failed: Bool

    public init(
        itemId: String,
        positionTicks: Int64?,
        playSessionId: String? = nil,
        mediaSourceId: String? = nil,
        liveStreamId: String? = nil,
        playlistItemId: String? = nil,
        failed: Bool = false,
    ) {
        self.itemId = itemId
        self.positionTicks = positionTicks.map { max(0, $0) }
        self.playSessionId = playSessionId
        self.mediaSourceId = mediaSourceId
        self.liveStreamId = liveStreamId
        self.playlistItemId = playlistItemId
        self.failed = failed
    }

    private enum CodingKeys: String, CodingKey {
        case itemId = "ItemId"
        case positionTicks = "PositionTicks"
        case playSessionId = "PlaySessionId"
        case mediaSourceId = "MediaSourceId"
        case liveStreamId = "LiveStreamId"
        case playlistItemId = "PlaylistItemId"
        case failed = "Failed"
    }
}

/// What this app can do when it is controlled from another device.
public struct ClientCapabilitiesPayload: Codable, Sendable, Equatable {
    /// `Video`, `Audio`, `Photo` or `Book`.
    public var playableMediaTypes: [String]
    /// Jellyfin's `GeneralCommandType`, such as `DisplayMessage` or `SetVolume`.
    public var supportedCommands: [String]
    /// Whether other devices may control playback here. That needs an open WebSocket.
    public var supportsMediaControl: Bool
    /// Whether the device ID stays the same between launches.
    public var supportsPersistentIdentifier: Bool
    public var appStoreUrl: String?
    public var iconUrl: String?

    public init(
        playableMediaTypes: [String],
        supportedCommands: [String] = [],
        supportsMediaControl: Bool = false,
        supportsPersistentIdentifier: Bool = true,
        appStoreUrl: String? = nil,
        iconUrl: String? = nil,
    ) {
        self.playableMediaTypes = playableMediaTypes
        self.supportedCommands = supportedCommands
        self.supportsMediaControl = supportsMediaControl
        self.supportsPersistentIdentifier = supportsPersistentIdentifier
        self.appStoreUrl = appStoreUrl
        self.iconUrl = iconUrl
    }

    private enum CodingKeys: String, CodingKey {
        case playableMediaTypes = "PlayableMediaTypes"
        case supportedCommands = "SupportedCommands"
        case supportsMediaControl = "SupportsMediaControl"
        case supportsPersistentIdentifier = "SupportsPersistentIdentifier"
        case appStoreUrl = "AppStoreUrl"
        case iconUrl = "IconUrl"
    }
}

/// The endpoints behind the playback reports of `JellyfinClient`. All of them answer with 204 and no body.
enum JellyfinSessionRequests {
    struct ReportCapabilities: JellyfinRequestType {
        let payload: ClientCapabilitiesPayload
        let path = "/Sessions/Capabilities/Full"
        let method = HTTPMethod.post
        var body: JellyfinRequestBody {
            .encodable(payload)
        }
    }

    struct ReportPlaybackStart: JellyfinRequestType {
        let payload: PlaybackStartPayload
        let path = "/Sessions/Playing"
        let method = HTTPMethod.post
        var body: JellyfinRequestBody {
            .encodable(payload)
        }
    }

    struct ReportPlaybackProgress: JellyfinRequestType {
        let payload: PlaybackProgressPayload
        let path = "/Sessions/Playing/Progress"
        let method = HTTPMethod.post
        var body: JellyfinRequestBody {
            .encodable(payload)
        }
    }

    struct ReportPlaybackPing: JellyfinRequestType {
        let playSessionId: String
        let path = "/Sessions/Playing/Ping"
        let method = HTTPMethod.post
        var queryItems: [URLQueryItem] {
            [URLQueryItem(name: "playSessionId", value: playSessionId)]
        }
    }

    struct ReportPlaybackStopped: JellyfinRequestType {
        let payload: PlaybackStopPayload
        let path = "/Sessions/Playing/Stopped"
        let method = HTTPMethod.post
        var body: JellyfinRequestBody {
            .encodable(payload)
        }
    }
}

public extension JellyfinClient {
    func reportCapabilities(_ payload: ClientCapabilitiesPayload) async throws {
        _ = try await send(JellyfinSessionRequests.ReportCapabilities(payload: payload))
    }

    func reportPlaybackStart(_ payload: PlaybackStartPayload) async throws {
        _ = try await send(JellyfinSessionRequests.ReportPlaybackStart(payload: payload))
    }

    /// Send it every few seconds, and at once after a pause, a seek or a change of track.
    func reportPlaybackProgress(_ payload: PlaybackProgressPayload) async throws {
        _ = try await send(JellyfinSessionRequests.ReportPlaybackProgress(payload: payload))
    }

    /// Keeps a transcoding job alive while no progress is reported, for example during a long pause.
    func reportPlaybackPing(playSessionId: String) async throws {
        _ = try await send(JellyfinSessionRequests.ReportPlaybackPing(playSessionId: playSessionId))
    }

    func reportPlaybackStopped(_ payload: PlaybackStopPayload) async throws {
        _ = try await send(JellyfinSessionRequests.ReportPlaybackStopped(payload: payload))
    }
}
