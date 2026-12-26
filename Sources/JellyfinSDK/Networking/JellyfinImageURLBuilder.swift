import Alamofire
import Foundation

/// Builds image, stream and WebSocket URLs. Image URLs carry no credential: load them with
/// `JellyfinClient.authorizationHeaderValue`.
public struct JellyfinImageURLBuilder: Sendable, Equatable {
    public enum ImageType: String, Sendable, CaseIterable {
        case primary = "Primary"
        case art = "Art"
        case backdrop = "Backdrop"
        case banner = "Banner"
        case logo = "Logo"
        case thumb = "Thumb"
        case disc = "Disc"
        case box = "Box"
        case screenshot = "Screenshot"
        case menu = "Menu"
        case chapter = "Chapter"
        case boxRear = "BoxRear"
        case profile = "Profile"
    }

    /// What the server converts an image to.
    public enum ImageFormat: String, Sendable, CaseIterable {
        case bmp = "Bmp"
        case gif = "Gif"
        case jpg = "Jpg"
        case png = "Png"
        case webp = "Webp"
        case svg = "Svg"
    }

    /// Everything the server can do to an item's image. `nil` leaves a parameter out.
    public struct ImageOptions: Sendable, Equatable {
        public var maxWidth: Int?
        public var maxHeight: Int?
        public var width: Int?
        public var height: Int?
        /// 0 to 100.
        public var quality: Int?
        /// Together with `fillHeight`: the smallest size that covers this box.
        public var fillWidth: Int?
        public var fillHeight: Int?
        /// The image's tag. The URL changes with it, so that a cached image is never outdated.
        public var tag: String?
        public var format: ImageFormat?
        /// Draws a progress bar, 0 to 100.
        public var percentPlayed: Double?
        /// Draws a badge with this number.
        public var unplayedCount: Int?
        public var blur: Int?
        /// Behind transparent images, such as `#00a4dc`.
        public var backgroundColor: String?
        public var foregroundLayer: String?
        /// Position among several images of the same type (backdrops).
        public var imageIndex: Int?

        public init(
            maxWidth: Int? = nil,
            maxHeight: Int? = nil,
            width: Int? = nil,
            height: Int? = nil,
            quality: Int? = nil,
            fillWidth: Int? = nil,
            fillHeight: Int? = nil,
            tag: String? = nil,
            format: ImageFormat? = nil,
            percentPlayed: Double? = nil,
            unplayedCount: Int? = nil,
            blur: Int? = nil,
            backgroundColor: String? = nil,
            foregroundLayer: String? = nil,
            imageIndex: Int? = nil,
        ) {
            self.maxWidth = maxWidth
            self.maxHeight = maxHeight
            self.width = width
            self.height = height
            self.quality = quality
            self.fillWidth = fillWidth
            self.fillHeight = fillHeight
            self.tag = tag
            self.format = format
            self.percentPlayed = percentPlayed
            self.unplayedCount = unplayedCount
            self.blur = blur
            self.backgroundColor = backgroundColor
            self.foregroundLayer = foregroundLayer
            self.imageIndex = imageIndex
        }

        fileprivate var queryItems: [URLQueryItem] {
            let numbers = [
                ("maxWidth", maxWidth), ("maxHeight", maxHeight), ("width", width), ("height", height),
                ("quality", quality), ("fillWidth", fillWidth), ("fillHeight", fillHeight),
                ("unplayedCount", unplayedCount), ("blur", blur), ("imageIndex", imageIndex),
            ].map { ($0, $1.map(String.init)) }
            let texts = [
                ("tag", tag.nonEmpty), ("format", format?.rawValue), ("percentPlayed", percentPlayed.map { "\($0)" }),
                ("backgroundColor", backgroundColor.nonEmpty), ("foregroundLayer", foregroundLayer.nonEmpty),
            ]
            return (numbers + texts).compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        }
    }

    public let serverURL: URL

    public init(serverURL: URL) {
        self.serverURL = serverURL
    }

    /// - Parameters:
    ///   - tag: The image's tag. The URL changes with it, so that a cached image is never outdated.
    ///   - index: Position among several images of the same type (backdrops).
    /// - Returns: `nil` for an ID that cannot be part of a URL, or a negative index.
    public func itemImage(
        itemId: String,
        type: ImageType = .primary,
        tag: String? = nil,
        index: Int? = nil,
        maxWidth: Int? = nil,
        quality: Int? = nil,
    ) -> URL? {
        guard index ?? 0 >= 0, let item = try? JellyfinPath.build("Items", itemId, "Images", type.rawValue) else { return nil }
        return url(
            path: item + (index.map { "/\($0)" } ?? ""),
            queryItems: ImageOptions(maxWidth: maxWidth, quality: quality, tag: tag).queryItems,
        )
    }

    /// - Returns: `nil` for an ID that cannot be part of a URL, or a negative index.
    public func itemImage(itemId: String, type: ImageType = .primary, options: ImageOptions) -> URL? {
        guard options.imageIndex ?? 0 >= 0,
              let path = try? JellyfinPath.build("Items", itemId, "Images", type.rawValue)
        else { return nil }
        return url(path: path, queryItems: options.queryItems)
    }

    /// - Parameters:
    ///   - maxWidth: Ignored since Jellyfin 10.11, like `quality`.
    /// - Returns: `nil` for a blank ID.
    public func userImage(
        userId: String,
        tag: String? = nil,
        maxWidth: Int? = nil,
        quality: Int? = nil,
        format: ImageFormat? = nil,
    ) -> URL? {
        guard let userId = userId.nonEmpty else { return nil }
        let options = ImageOptions(maxWidth: maxWidth, quality: quality, tag: tag, format: format)
        return url(path: "/UserImage", queryItems: options.queryItems + [URLQueryItem(name: "userId", value: userId)])
    }

    /// The server's WebSocket. Contains the access token, because the handshake cannot always carry headers. Never log it
    /// without `JellyfinLogRedactor.redactedURL(_:)`.
    /// - Parameter deviceId: The `JellyfinDeviceMetadataProvider.deviceId` the token was issued to.
    /// - Returns: `nil` for an unusable `baseURL`, or a blank token or device ID.
    public static func webSocketURL(baseURL: URL, accessToken: String, deviceId: String) -> URL? {
        guard let accessToken = accessToken.nonEmpty, let deviceId = deviceId.nonEmpty,
              let url = JellyfinImageURLBuilder(serverURL: baseURL).authenticatedURL(
                  path: "/socket", queryItems: [URLQueryItem(name: "deviceId", value: deviceId)], accessToken: accessToken,
              ),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        components.scheme = components.scheme?.lowercased() == "https" ? "wss" : "ws"
        return components.url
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

    private struct Resource: JellyfinRequestType {
        let path: String
        let queryItems: [URLQueryItem]
        var method: HTTPMethod {
            .get
        }
    }
}
