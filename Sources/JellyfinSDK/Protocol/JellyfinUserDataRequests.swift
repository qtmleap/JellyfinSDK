import Alamofire
import Foundation

/// Changes to a user's data of one item. The server keeps whatever is `nil`.
public struct UpdateUserItemDataPayload: Encodable, Sendable, Equatable {
    public var playbackPositionTicks: Int64?
    public var playCount: Int?
    public var isFavorite: Bool?
    public var played: Bool?
    public var lastPlayedDate: Date?
    public var likes: Bool?
    /// 0 to 10.
    public var rating: Double?

    public init(
        playbackPositionTicks: Int64? = nil,
        playCount: Int? = nil,
        isFavorite: Bool? = nil,
        played: Bool? = nil,
        lastPlayedDate: Date? = nil,
        likes: Bool? = nil,
        rating: Double? = nil,
    ) {
        self.playbackPositionTicks = playbackPositionTicks
        self.playCount = playCount
        self.isFavorite = isFavorite
        self.played = played
        self.lastPlayedDate = lastPlayedDate
        self.likes = likes
        self.rating = rating
    }

    private enum CodingKeys: String, CodingKey {
        case playbackPositionTicks = "PlaybackPositionTicks"
        case playCount = "PlayCount"
        case isFavorite = "IsFavorite"
        case played = "Played"
        case lastPlayedDate = "LastPlayedDate"
        case likes = "Likes"
        case rating = "Rating"
    }
}

/// The endpoints behind the user data methods of `JellyfinClient`. The server may answer all of them with nothing.
enum JellyfinUserDataRequests {
    struct GetUserItemData: JellyfinRequestType {
        typealias ResponseType = UserItemDataDTO?
        let path: String
        let queryItems: [URLQueryItem]
        let method = HTTPMethod.get

        init(itemId: String, userId: String? = nil) throws {
            path = try "/UserItems/\(JellyfinPath.segment(itemId))/UserData"
            queryItems = JellyfinQuery.items([("userId", userId)])
        }
    }

    struct UpdateUserItemData: JellyfinRequestType {
        typealias ResponseType = UserItemDataDTO?
        let path: String
        let queryItems: [URLQueryItem]
        let payload: UpdateUserItemDataPayload
        let method = HTTPMethod.post
        var body: JellyfinRequestBody {
            .encodable(payload)
        }

        init(itemId: String, userId: String? = nil, payload: UpdateUserItemDataPayload) throws {
            path = try "/UserItems/\(JellyfinPath.segment(itemId))/UserData"
            queryItems = JellyfinQuery.items([("userId", userId)])
            self.payload = payload
        }
    }

    struct MarkFavoriteItem: JellyfinRequestType {
        typealias ResponseType = UserItemDataDTO?
        let path: String
        let queryItems: [URLQueryItem]
        let method = HTTPMethod.post

        init(itemId: String, userId: String? = nil) throws {
            path = try "/UserFavoriteItems/\(JellyfinPath.segment(itemId))"
            queryItems = JellyfinQuery.items([("userId", userId)])
        }
    }

    struct UnmarkFavoriteItem: JellyfinRequestType {
        typealias ResponseType = UserItemDataDTO?
        let path: String
        let queryItems: [URLQueryItem]
        let method = HTTPMethod.delete

        init(itemId: String, userId: String? = nil) throws {
            path = try "/UserFavoriteItems/\(JellyfinPath.segment(itemId))"
            queryItems = JellyfinQuery.items([("userId", userId)])
        }
    }

    struct MarkPlayedItem: JellyfinRequestType {
        typealias ResponseType = UserItemDataDTO?
        let path: String
        let queryItems: [URLQueryItem]
        let method = HTTPMethod.post

        init(itemId: String, userId: String? = nil) throws {
            path = try "/UserPlayedItems/\(JellyfinPath.segment(itemId))"
            queryItems = JellyfinQuery.items([("userId", userId)])
        }
    }

    struct UnmarkPlayedItem: JellyfinRequestType {
        typealias ResponseType = UserItemDataDTO?
        let path: String
        let queryItems: [URLQueryItem]
        let method = HTTPMethod.delete

        init(itemId: String, userId: String? = nil) throws {
            path = try "/UserPlayedItems/\(JellyfinPath.segment(itemId))"
            queryItems = JellyfinQuery.items([("userId", userId)])
        }
    }
}

/// In all of these a `userId` of `nil` is the user of the access token. The changes return the item's new data, or `nil`
/// when the server confirms without sending it.
public extension JellyfinClient {
    func userItemData(itemId: String, userId: String? = nil) async throws -> UserItemDataDTO? {
        try await send(JellyfinUserDataRequests.GetUserItemData(itemId: itemId, userId: userId))
    }

    @discardableResult
    func updateUserItemData(
        itemId: String,
        userId: String? = nil,
        _ payload: UpdateUserItemDataPayload,
    ) async throws -> UserItemDataDTO? {
        try await send(JellyfinUserDataRequests.UpdateUserItemData(itemId: itemId, userId: userId, payload: payload))
    }

    @discardableResult
    func markFavorite(itemId: String, userId: String? = nil) async throws -> UserItemDataDTO? {
        try await send(JellyfinUserDataRequests.MarkFavoriteItem(itemId: itemId, userId: userId))
    }

    @discardableResult
    func unmarkFavorite(itemId: String, userId: String? = nil) async throws -> UserItemDataDTO? {
        try await send(JellyfinUserDataRequests.UnmarkFavoriteItem(itemId: itemId, userId: userId))
    }

    /// Also forgets the position where playback stopped.
    @discardableResult
    func markPlayed(itemId: String, userId: String? = nil) async throws -> UserItemDataDTO? {
        try await send(JellyfinUserDataRequests.MarkPlayedItem(itemId: itemId, userId: userId))
    }

    @discardableResult
    func unmarkPlayed(itemId: String, userId: String? = nil) async throws -> UserItemDataDTO? {
        try await send(JellyfinUserDataRequests.UnmarkPlayedItem(itemId: itemId, userId: userId))
    }
}
