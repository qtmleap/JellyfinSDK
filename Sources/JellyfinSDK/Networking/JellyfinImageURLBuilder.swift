import Alamofire
import Foundation

/// Builds image and stream URLs. Image URLs carry no credential: load them with `JellyfinClient.authorizationHeaderValue`.
public struct JellyfinImageURLBuilder: Sendable, Equatable {
    public enum ImageType: String, Sendable, CaseIterable {
        case primary = "Primary"
        case backdrop = "Backdrop"
        case thumb = "Thumb"
        case logo = "Logo"
        case banner = "Banner"
    }

    public let serverURL: URL

    public init(serverURL: URL) {
        self.serverURL = serverURL
    }

    /// - Parameters:
    ///   - tag: The image's tag. The URL changes with it, so that a cached image is never outdated.
    ///   - index: Position among several images of the same type (backdrops).
    /// - Returns: `nil` for an ID that cannot be part of a URL.
    public func itemImage(
        itemId: String,
        type: ImageType = .primary,
        tag: String? = nil,
        index: Int? = nil,
        maxWidth: Int? = nil,
        quality: Int? = nil,
    ) -> URL? {
        guard let item = try? JellyfinPath.build("Items", itemId, "Images", type.rawValue) else { return nil }
        return url(
            path: item + (index.map { "/\($0)" } ?? ""),
            queryItems: Self.imageQuery(tag: tag, maxWidth: maxWidth, quality: quality),
        )
    }

    public func userImage(userId: String, tag: String? = nil, maxWidth: Int? = nil, quality: Int? = nil) -> URL? {
        guard let path = try? JellyfinPath.build("Users", userId, "Images", "Primary") else { return nil }
        return url(path: path, queryItems: Self.imageQuery(tag: tag, maxWidth: maxWidth, quality: quality))
    }

    /// A URL that contains the access token, for players that cannot send headers (`AVPlayer` with HLS). Never log it
    /// without `JellyfinLogRedactor.redactedURL(_:)`.
    /// - Parameter path: Percent-encoded; see `JellyfinPath`.
    public func authenticatedURL(path: String, queryItems: [URLQueryItem] = [], accessToken: String) -> URL? {
        let others = queryItems.filter { !["apikey", "api_key"].contains($0.name.lowercased()) }
        return url(path: path, queryItems: others + [URLQueryItem(name: "ApiKey", value: accessToken)])
    }

    private func url(path: String, queryItems: [URLQueryItem]) -> URL? {
        try? Resource(path: path, queryItems: queryItems).asURLRequest(baseURL: serverURL).url
    }

    private static func imageQuery(tag: String?, maxWidth: Int?, quality: Int?) -> [URLQueryItem] {
        [("tag", tag.nonEmpty), ("maxWidth", maxWidth.map(String.init)), ("quality", quality.map(String.init))]
            .compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
    }

    private struct Resource: JellyfinRequestType {
        let path: String
        let queryItems: [URLQueryItem]
        var method: HTTPMethod {
            .get
        }
    }
}
