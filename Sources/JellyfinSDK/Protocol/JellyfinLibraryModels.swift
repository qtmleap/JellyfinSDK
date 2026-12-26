import Foundation

// Names such as `type` stay strings: a server newer than this package may send values it does not know, and one of them
// must not make a whole list unreadable. For the same reason only an item's ID is required.

/// One page of a list.
public struct QueryResult<Item: Decodable & Sendable>: Decodable, Sendable {
    public let items: [Item]
    /// The size of the whole list, not of this page.
    public let totalRecordCount: Int
    public let startIndex: Int

    public init(items: [Item], totalRecordCount: Int, startIndex: Int = 0) {
        self.items = items
        self.totalRecordCount = totalRecordCount
        self.startIndex = startIndex
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([Item].self, forKey: .items) ?? []
        totalRecordCount = try container.decodeIfPresent(Int.self, forKey: .totalRecordCount) ?? items.count
        startIndex = try container.decodeIfPresent(Int.self, forKey: .startIndex) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case items = "Items"
        case totalRecordCount = "TotalRecordCount"
        case startIndex = "StartIndex"
    }
}

extension QueryResult: Equatable where Item: Equatable {}

/// What one user did with one item.
public struct UserItemDataDTO: Codable, Sendable, Equatable {
    public var playbackPositionTicks: Int64?
    public var playCount: Int?
    public var isFavorite: Bool?
    public var played: Bool?
    public var lastPlayedDate: Date?
    /// Of a series, season or album.
    public var unplayedItemCount: Int?
    /// 0 to 100.
    public var playedPercentage: Double?
    public var key: String?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case playbackPositionTicks = "PlaybackPositionTicks"
        case playCount = "PlayCount"
        case isFavorite = "IsFavorite"
        case played = "Played"
        case lastPlayedDate = "LastPlayedDate"
        case unplayedItemCount = "UnplayedItemCount"
        case playedPercentage = "PlayedPercentage"
        case key = "Key"
    }
}

/// A video, audio, subtitle or lyrics track of a `MediaSourceDTO`.
public struct MediaStreamDTO: Codable, Sendable, Equatable {
    /// `Audio`, `Video`, `Subtitle`, `EmbeddedImage`, `Data` or `Lyric`.
    public var type: String?
    public var codec: String?
    public var language: String?
    public var displayTitle: String?
    /// The number to name this track with, for example in `PlaybackProgressPayload`.
    public var index: Int?
    public var isDefault: Bool?
    public var isForced: Bool?
    public var isExternal: Bool?
    /// `Encode`, `Embed`, `External`, `Hls` or `Drop`. Subtitles only.
    public var deliveryMethod: String?
    /// Relative to the server, unless the subtitles are hosted elsewhere.
    public var deliveryUrl: String?
    public var channels: Int?
    public var sampleRate: Int?
    public var bitRate: Int?
    public var width: Int?
    public var height: Int?
    /// `SDR` or `HDR`.
    public var videoRange: String?
    /// Such as `HDR10` or `DOVIWithHDR10`.
    public var videoRangeType: String?
    public var colorTransfer: String?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case type = "Type"
        case codec = "Codec"
        case language = "Language"
        case displayTitle = "DisplayTitle"
        case index = "Index"
        case isDefault = "IsDefault"
        case isForced = "IsForced"
        case isExternal = "IsExternal"
        case deliveryMethod = "DeliveryMethod"
        case deliveryUrl = "DeliveryUrl"
        case channels = "Channels"
        case sampleRate = "SampleRate"
        case bitRate = "BitRate"
        case width = "Width"
        case height = "Height"
        case videoRange = "VideoRange"
        case videoRangeType = "VideoRangeType"
        case colorTransfer = "ColorTransfer"
    }
}

/// One version of an item, such as a file.
public struct MediaSourceDTO: Codable, Sendable, Equatable {
    public var id: String?
    public var name: String?
    public var path: String?
    public var container: String?
    /// In bytes.
    public var size: Int64?
    public var bitrate: Int?
    public var runTimeTicks: Int64?
    public var supportsDirectPlay: Bool?
    public var supportsDirectStream: Bool?
    public var supportsTranscoding: Bool?
    /// Relative to the server. Only in answers about playback.
    public var transcodingUrl: String?
    public var eTag: String?
    public var mediaStreams: [MediaStreamDTO]?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case path = "Path"
        case container = "Container"
        case size = "Size"
        case bitrate = "Bitrate"
        case runTimeTicks = "RunTimeTicks"
        case supportsDirectPlay = "SupportsDirectPlay"
        case supportsDirectStream = "SupportsDirectStream"
        case supportsTranscoding = "SupportsTranscoding"
        case transcodingUrl = "TranscodingUrl"
        case eTag = "ETag"
        case mediaStreams = "MediaStreams"
    }
}

/// Anything in a library: a movie, series, episode, album, track, book, folder and so on, told apart by `type`.
///
/// Most properties exist only for some types, and lists leave many out unless `JellyfinItemsQuery.fields` names them.
public struct BaseItemDTO: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var name: String?
    public var originalTitle: String?
    /// Such as `Movie`, `Episode`, `MusicAlbum`, `Audio` or `Book`.
    public var type: String?
    /// Such as `movies`, `tvshows`, `music` or `books`. Libraries only.
    public var collectionType: String?
    public var overview: String?
    public var productionYear: Int?
    public var premiereDate: Date?
    public var dateCreated: Date?
    public var runTimeTicks: Int64?
    public var communityRating: Double?
    public var officialRating: String?
    /// The number of an episode, season or track.
    public var indexNumber: Int?
    /// The season of an episode, or the disc of a track.
    public var parentIndexNumber: Int?
    public var seriesId: String?
    public var seriesName: String?
    public var seasonId: String?
    public var seasonName: String?
    public var album: String?
    public var albumId: String?
    public var albumArtist: String?
    public var artists: [String]?
    public var genres: [String]?
    public var tags: [String]?
    /// By image type, such as `Primary`.
    public var imageTags: [String: String]?
    public var backdropImageTags: [String]?
    public var parentBackdropImageTags: [String]?
    public var parentLogoImageTag: String?
    public var seriesPrimaryImageTag: String?
    public var userData: UserItemDataDTO?
    public var mediaSources: [MediaSourceDTO]?
    public var childCount: Int?
    /// Such as all episodes of a series, where `childCount` is its seasons.
    public var recursiveItemCount: Int?
    public var path: String?
    public var container: String?

    public init(id: String) {
        self.id = id
    }

    private enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case originalTitle = "OriginalTitle"
        case type = "Type"
        case collectionType = "CollectionType"
        case overview = "Overview"
        case productionYear = "ProductionYear"
        case premiereDate = "PremiereDate"
        case dateCreated = "DateCreated"
        case runTimeTicks = "RunTimeTicks"
        case communityRating = "CommunityRating"
        case officialRating = "OfficialRating"
        case indexNumber = "IndexNumber"
        case parentIndexNumber = "ParentIndexNumber"
        case seriesId = "SeriesId"
        case seriesName = "SeriesName"
        case seasonId = "SeasonId"
        case seasonName = "SeasonName"
        case album = "Album"
        case albumId = "AlbumId"
        case albumArtist = "AlbumArtist"
        case artists = "Artists"
        case genres = "Genres"
        case tags = "Tags"
        case imageTags = "ImageTags"
        case backdropImageTags = "BackdropImageTags"
        case parentBackdropImageTags = "ParentBackdropImageTags"
        case parentLogoImageTag = "ParentLogoImageTag"
        case seriesPrimaryImageTag = "SeriesPrimaryImageTag"
        case userData = "UserData"
        case mediaSources = "MediaSources"
        case childCount = "ChildCount"
        case recursiveItemCount = "RecursiveItemCount"
        case path = "Path"
        case container = "Container"
    }
}

/// One image of an item.
public struct ImageInfoDTO: Codable, Sendable, Equatable {
    /// Such as `Primary` or `Backdrop`.
    public var imageType: String?
    /// Only of types an item can have several of.
    public var imageIndex: Int?
    public var imageTag: String?
    public var width: Int?
    public var height: Int?
    public var blurHash: String?
    /// In bytes.
    public var size: Int64?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case imageType = "ImageType"
        case imageIndex = "ImageIndex"
        case imageTag = "ImageTag"
        case width = "Width"
        case height = "Height"
        case blurHash = "BlurHash"
        case size = "Size"
    }
}
