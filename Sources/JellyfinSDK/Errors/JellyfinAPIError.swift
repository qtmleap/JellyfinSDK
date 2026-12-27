import Alamofire
import Foundation

/// Why a request failed. Never carries a response body, a URL or a header value, so it is safe to log and to show.
public enum JellyfinAPIError: Error, Sendable, Equatable, LocalizedError {
    case invalidServerURL
    /// HTTP 401: the credentials or the token were refused.
    case unauthorized
    /// HTTP 403: the login is valid but lacks the permission.
    case forbidden
    case notFound
    case rateLimited(retryAfter: TimeInterval?)
    /// HTTP 503: the server is starting, migrating or overloaded. `retryAfter` is in seconds, when the server said so.
    case serviceUnavailable(retryAfter: TimeInterval?)
    /// HTTP 410: an old endpoint that this server has turned off.
    case endpointObsolete
    case httpError(statusCode: Int)
    case quickConnectDisabled
    case quickConnectExpired
    case networkUnavailable
    case timeout
    /// TLS could not be negotiated, for example because the port only speaks plain HTTP. No certificate was refused.
    case sslError
    /// The server showed a certificate that is not trusted, or a certificate for this device was missing or refused.
    /// Somebody may be intercepting the connection, so this never leads to an attempt over plain HTTP.
    case untrustedCertificate
    /// Plain HTTP was not allowed, by App Transport Security or by a `JellyfinInsecureConnectionPolicy`.
    case insecureConnectionBlocked
    /// The user has not allowed this app to use the local network.
    case localNetworkDenied
    /// `code` is `JellyfinLogRedactor.errorKind(_:)` of the underlying error, such as `NSURLErrorDomain#-1004`.
    case transportError(code: String)
    /// `kind` names the sort of failure, never what the server sent.
    case decodingError(kind: String)
    case cancelled

    /// Whether repeating the same request later may succeed.
    public var isTransient: Bool {
        switch self {
            case .rateLimited, .serviceUnavailable, .networkUnavailable, .timeout, .transportError:
                true
            case let .httpError(statusCode):
                statusCode == 408 || (500 ... 599).contains(statusCode)
            default:
                false
        }
    }

    /// The server could not be reached at all, as opposed to answering with a failure. Another address may work then,
    /// possibly an unencrypted one, so a refused certificate must never count.
    var isConnectionFailure: Bool {
        switch self {
            case .networkUnavailable, .timeout, .sslError, .transportError: true
            default: false
        }
    }

    public var errorDescription: String? {
        switch self {
            case .invalidServerURL: "The server address is not valid."
            case .unauthorized: "The server refused the credentials."
            case .forbidden: "The server denied access."
            case .notFound: "The server could not find the requested item."
            case .rateLimited: "The server received too many requests."
            case let .httpError(statusCode): "The server answered with status \(statusCode)."
            case .serviceUnavailable: "The server is not ready yet."
            case .endpointObsolete: "The server no longer supports this request."
            default: transportDescription
        }
    }

    private var transportDescription: String {
        switch self {
            case .quickConnectDisabled: "Quick Connect is turned off on this server."
            case .quickConnectExpired: "The Quick Connect code has expired."
            case .networkUnavailable: "There is no network connection."
            case .timeout: "The server did not answer in time."
            case .sslError: "A secure connection to the server could not be made."
            case .untrustedCertificate: "The server's certificate is not trusted."
            case .insecureConnectionBlocked: "An unencrypted connection to the server is not allowed."
            case .localNetworkDenied: "The app is not allowed to use the local network."
            case let .transportError(code): "The server could not be reached (\(code))."
            case let .decodingError(kind): "The server's answer could not be read (\(kind))."
            default: "The request was cancelled."
        }
    }
}

// MARK: - Mapping

extension JellyfinAPIError {
    /// - Parameters:
    ///   - response: An answer outside 200 ..< 300.
    ///   - now: What a `Retry-After` date is compared with.
    init(response: HTTPURLResponse, now: Date = Date()) {
        var retryAfter: TimeInterval? {
            response.value(forHTTPHeaderField: "Retry-After").flatMap { JellyfinRetryAfter.seconds(from: $0, now: now) }
        }
        switch response.statusCode {
            case 401: self = .unauthorized
            case 403: self = .forbidden
            case 404: self = .notFound
            case 410: self = .endpointObsolete
            case 429: self = .rateLimited(retryAfter: retryAfter)
            case 503: self = .serviceUnavailable(retryAfter: retryAfter)
            default: self = .httpError(statusCode: response.statusCode)
        }
    }

    /// - Parameter error: A failure without a usable HTTP response.
    init(transport error: any Error) {
        if let error = error as? JellyfinAPIError {
            self = error
            return
        }
        if error is CancellationError || error.asAFError?.isExplicitlyCancelledError == true {
            self = .cancelled
            return
        }
        if error.asAFError?.isServerTrustEvaluationError == true {
            self = .untrustedCertificate
            return
        }
        if let underlying = error.asAFError?.underlyingError {
            self.init(transport: underlying)
            return
        }
        // Reported as "offline" or "cannot connect", which would send the user looking in the wrong place.
        if JellyfinConnectionFailure.isLocalNetworkDenial(error) {
            self = .localNetworkDenied
            return
        }
        guard let urlError = error as? URLError else {
            self = .transportError(code: JellyfinLogRedactor.errorKind(error))
            return
        }
        self.init(urlError)
    }

    private init(_ urlError: URLError) {
        switch urlError.code {
            case .cancelled: self = .cancelled
            case .timedOut: self = .timeout
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
                self = .networkUnavailable
            case .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired:
                self = .untrustedCertificate
            case .secureConnectionFailed:
                self = JellyfinConnectionFailure.involvesCertificate(urlError) ? .untrustedCertificate : .sslError
            case .appTransportSecurityRequiresSecureConnection:
                self = .insecureConnectionBlocked
            default: self = .transportError(code: JellyfinLogRedactor.errorKind(urlError))
        }
    }
}

/// A request that could not be built. A programming error, or an ID from the server that cannot be used in a path.
public enum JellyfinRequestError: Error, Sendable, Equatable, LocalizedError {
    case invalidPathSegment
    case invalidPath
    case invalidBody

    public var errorDescription: String? {
        "The request could not be created."
    }
}
