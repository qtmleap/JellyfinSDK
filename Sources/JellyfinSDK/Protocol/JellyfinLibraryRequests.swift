import Alamofire
import Foundation

public enum JellyfinSortOrder: String, Sendable, Equatable {
    case ascending = "Ascending"
    case descending = "Descending"
}

/// What `JellyfinClient.items(_:)` returns. Everything left out is up to the server.
///
/// The strings are Jellyfin's own names, such as `MusicAlbum` (`BaseItemKind`), `SortName` (`ItemSortBy`), `Overview`
/// (`ItemFields`) and `IsFavorite` (`ItemFilter`).
public struct JellyfinItemsQuery: Sendable, Equatable {
    /// `nil` is the user of the access token. Only administrators may name another one.
    public var userId: String?
    public var parentId: String?
    public var includeItemTypes: [String]
    /// Whether to include what is inside of the parent's folders.
    public var recursive: Bool?
    public var searchTerm: String?
    public var sortBy: [String]
    /// One for all of `sortBy`, or one for each.
    public var sortOrder: [JellyfinSortOrder]
    public var startIndex: Int?
    public var limit: Int?
    /// Properties of `BaseItemDTO` the server only sends on request.
    public var fields: [String]
    public var filters: [String]
    /// Names, not IDs.
    public var genres: [String]
    public var artistIds: [String]
    public var albumIds: [String]
    public var enableImages: Bool?
    public var enableUserData: Bool?

    public init(
        userId: String? = nil,
        parentId: String? = nil,
        includeItemTypes: [String] = [],
        recursive: Bool? = nil,
        searchTerm: String? = nil,
        sortBy: [String] = [],
        sortOrder: [JellyfinSortOrder] = [],
        startIndex: Int? = nil,
        limit: Int? = nil,
        fields: [String] = [],
        filters: [String] = [],
        genres: [String] = [],
        artistIds: [String] = [],
        albumIds: [String] = [],
        enableImages: Bool? = nil,
        enableUserData: Bool? = nil,
    ) {
        self.userId = userId
        self.parentId = parentId
        self.includeItemTypes = includeItemTypes
        self.recursive = recursive
        self.searchTerm = searchTerm
        self.sortBy = sortBy
        self.sortOrder = sortOrder
        self.startIndex = startIndex
        self.limit = limit
        self.fields = fields
        self.filters = filters
        self.genres = genres
        self.artistIds = artistIds
        self.albumIds = albumIds
        self.enableImages = enableImages
        self.enableUserData = enableUserData
    }

    var queryItems: [URLQueryItem] {
        JellyfinQuery.items([
            ("userId", userId),
            ("parentId", parentId),
            ("includeItemTypes", JellyfinQuery.list(includeItemTypes)),
            ("recursive", recursive.map(String.init)),
            ("searchTerm", searchTerm),
            ("sortBy", JellyfinQuery.list(sortBy)),
            ("sortOrder", JellyfinQuery.list(sortOrder.map(\.rawValue))),
            ("startIndex", startIndex.map(String.init)),
            ("limit", limit.map(String.init)),
            ("fields", JellyfinQuery.list(fields)),
            ("filters", JellyfinQuery.list(filters)),
            ("genres", JellyfinQuery.list(genres, separator: "|")),
            ("artistIds", JellyfinQuery.list(artistIds)),
            ("albumIds", JellyfinQuery.list(albumIds)),
            ("enableImages", enableImages.map(String.init)),
            ("enableUserData", enableUserData.map(String.init)),
        ])
    }
}

/// The endpoints behind the library methods of `JellyfinClient`.
enum JellyfinLibraryRequests {
    struct GetUserViews: JellyfinRequestType {
        typealias ResponseType = QueryResult<BaseItemDTO>
        var userId: String?
        let path = "/UserViews"
        let method = HTTPMethod.get
        var queryItems: [URLQueryItem] {
            JellyfinQuery.items([("userId", userId)])
        }
    }

    struct GetItems: JellyfinRequestType {
        typealias ResponseType = QueryResult<BaseItemDTO>
        let query: JellyfinItemsQuery
        let path = "/Items"
        let method = HTTPMethod.get
        var queryItems: [URLQueryItem] {
            query.queryItems
        }
    }

    struct GetItem: JellyfinRequestType {
        typealias ResponseType = BaseItemDTO
        let path: String
        let userId: String?
        let method = HTTPMethod.get
        var queryItems: [URLQueryItem] {
            JellyfinQuery.items([("userId", userId)])
        }

        init(itemId: String, userId: String? = nil) throws {
            path = try "/Items/\(JellyfinPath.segment(itemId))"
            self.userId = userId
        }
    }

    /// Unlike the other lists, the answer is a bare array.
    struct GetLatestItems: JellyfinRequestType {
        typealias ResponseType = [BaseItemDTO]
        var userId: String?
        var parentId: String?
        var limit: Int?
        var includeItemTypes: [String] = []
        let path = "/Items/Latest"
        let method = HTTPMethod.get
        var queryItems: [URLQueryItem] {
            JellyfinQuery.items([
                ("userId", userId),
                ("parentId", parentId),
                ("limit", limit.map(String.init)),
                ("includeItemTypes", JellyfinQuery.list(includeItemTypes)),
            ])
        }
    }

    struct GetResumeItems: JellyfinRequestType {
        typealias ResponseType = QueryResult<BaseItemDTO>
        var userId: String?
        var limit: Int?
        var mediaTypes: [String] = []
        var includeItemTypes: [String] = []
        let path = "/UserItems/Resume"
        let method = HTTPMethod.get
        var queryItems: [URLQueryItem] {
            JellyfinQuery.items([
                ("userId", userId),
                ("limit", limit.map(String.init)),
                ("mediaTypes", JellyfinQuery.list(mediaTypes)),
                ("includeItemTypes", JellyfinQuery.list(includeItemTypes)),
            ])
        }
    }

    struct GetItemImages: JellyfinRequestType {
        typealias ResponseType = [ImageInfoDTO]
        let path: String
        let method = HTTPMethod.get

        init(itemId: String) throws {
            path = try "/Items/\(JellyfinPath.segment(itemId))/Images"
        }
    }
}

/// In all of these a `userId` of `nil` is the user of the access token. Only administrators may name another one.
public extension JellyfinClient {
    /// The libraries on the user's home screen.
    func userViews(userId: String? = nil) async throws -> QueryResult<BaseItemDTO> {
        try await send(JellyfinLibraryRequests.GetUserViews(userId: userId))
    }

    func items(_ query: JellyfinItemsQuery) async throws -> QueryResult<BaseItemDTO> {
        try await send(JellyfinLibraryRequests.GetItems(query: query))
    }

    /// One item with all of its fields.
    func item(id: String, userId: String? = nil) async throws -> BaseItemDTO {
        try await send(JellyfinLibraryRequests.GetItem(itemId: id, userId: userId))
    }

    /// The newest items. Several new episodes or tracks come as their series or album.
    func latestItems(
        userId: String? = nil,
        parentId: String? = nil,
        limit: Int? = nil,
        includeItemTypes: [String] = [],
    ) async throws -> [BaseItemDTO] {
        try await send(JellyfinLibraryRequests.GetLatestItems(
            userId: userId, parentId: parentId, limit: limit, includeItemTypes: includeItemTypes,
        ))
    }

    /// The items that were started but not finished.
    func resumeItems(
        userId: String? = nil,
        limit: Int? = nil,
        mediaTypes: [String] = [],
        includeItemTypes: [String] = [],
    ) async throws -> QueryResult<BaseItemDTO> {
        try await send(JellyfinLibraryRequests.GetResumeItems(
            userId: userId, limit: limit, mediaTypes: mediaTypes, includeItemTypes: includeItemTypes,
        ))
    }

    /// Describes the images of an item. `JellyfinImageURLBuilder` makes their URLs.
    func itemImages(itemId: String) async throws -> [ImageInfoDTO] {
        try await send(JellyfinLibraryRequests.GetItemImages(itemId: itemId))
    }
}
