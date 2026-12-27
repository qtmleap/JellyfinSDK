import Alamofire
import Foundation
import os

/// The login a `JellyfinClient` uses at one moment.
public struct JellyfinSessionSnapshot: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public let serverURL: URL?
    public let userId: String?
    public let accessToken: String?
    /// Grows with every change of the login, also when the same account signs in again.
    public let epoch: Int

    public var description: String {
        "JellyfinSessionSnapshot(epoch: \(epoch), accessToken: \(accessToken == nil ? "nil" : "<REDACTED>"))"
    }

    public var debugDescription: String {
        description
    }

    /// - Parameter token: The token of `account`, which identifies a login that was created without a user ID.
    func belongs(to account: JellyfinAccount, accessToken token: String?) -> Bool {
        guard let serverURL, let accessToken else { return false }
        guard let userId else {
            // Independent servers may hand out the same token.
            return accessToken == token
                && ServerScope.connectionKey(for: serverURL) == ServerScope.connectionKey(for: account.serverURL)
        }
        return JellyfinAccount.accountKey(serverURL: serverURL, userId: userId) == account.accountKey
    }
}

/// The login the server refused.
public struct JellyfinUnauthorizedContext: Sendable, Equatable {
    public let serverURL: URL?
    public let userId: String?
    public let epoch: Int
}

public protocol JellyfinSessionDelegate: AnyObject, Sendable {
    /// The server refused the current token with HTTP 401. Called on an arbitrary thread, at most once per request.
    func didReceiveUnauthorized(_ context: JellyfinUnauthorizedContext)
    /// Called synchronously before the change returns to its caller. `nil` means signed out.
    func didChangeSession(_ snapshot: JellyfinSessionSnapshot?)
}

public extension JellyfinSessionDelegate {
    func didReceiveUnauthorized(_: JellyfinUnauthorizedContext) {}
    func didChangeSession(_: JellyfinSessionSnapshot?) {}
}

/// Sends typed requests with the current login. Add an app's endpoints with `JellyfinRequestType` and an extension.
///
/// Transfers that are not REST calls (WebSockets, streams, background downloads) stay outside: give them `serverURL` and
/// `authorizationHeaderValue`, and report their 401s with `noteUnauthorized(forToken:epoch:)`.
public final class JellyfinClient: Sendable {
    private struct Observers {
        weak var delegate: (any JellyfinSessionDelegate)?
        var onUnauthorized: (@Sendable (JellyfinUnauthorizedContext) -> Void)?
        var onSessionChange: (@Sendable (JellyfinSessionSnapshot?) -> Void)?
    }

    public let metadata: any JellyfinDeviceMetadataProvider
    private let transport: any JellyfinTransport
    private let state: JellyfinSessionState
    private let observers = OSAllocatedUnfairLock(initialState: Observers())
    private let logger = Logger(subsystem: "JellyfinSDK", category: "JellyfinClient")

    public init(
        metadata: any JellyfinDeviceMetadataProvider,
        serverURL: URL? = nil,
        userId: String? = nil,
        accessToken: String? = nil,
        transport: any JellyfinTransport = AlamofireJellyfinTransport(),
    ) {
        self.metadata = metadata
        self.transport = transport
        state = JellyfinSessionState(snapshot: JellyfinSessionSnapshot(
            serverURL: serverURL, userId: userId, accessToken: accessToken.nonEmpty, epoch: 0,
        ))
        state.setOnUnauthorized { [observers] context in
            let (delegate, handler) = observers.withLock { ($0.delegate, $0.onUnauthorized) }
            delegate?.didReceiveUnauthorized(context)
            handler?(context)
        }
    }

    // MARK: - Session

    /// Use it to read several values of the same login.
    public var session: JellyfinSessionSnapshot {
        state.snapshot
    }

    public var serverURL: URL? {
        session.serverURL
    }

    public var userId: String? {
        session.userId
    }

    public var accessToken: String? {
        session.accessToken
    }

    public var sessionEpoch: Int {
        session.epoch
    }

    /// The `Authorization` header for requests that other loaders send to the same server.
    public var authorizationHeaderValue: String {
        metadata.authorizationHeader(accessToken: accessToken)
    }

    /// Held weakly.
    public func setDelegate(_ delegate: (any JellyfinSessionDelegate)?) {
        observers.withLock { $0.delegate = delegate }
    }

    public func setOnUnauthorized(_ handler: (@Sendable (JellyfinUnauthorizedContext) -> Void)?) {
        observers.withLock { $0.onUnauthorized = handler }
    }

    public func setOnSessionChange(_ handler: (@Sendable (JellyfinSessionSnapshot?) -> Void)?) {
        observers.withLock { $0.onSessionChange = handler }
    }

    /// Makes `session` the current login. Does not store it; see `JellyfinAuthService.install(_:)`.
    public func activate(_ session: AuthenticatedSession) {
        activate(session.account, accessToken: session.accessToken)
    }

    func activate(_ account: JellyfinAccount, accessToken: String) {
        let snapshot = state.replace(serverURL: account.serverURL, userId: account.userId, accessToken: accessToken)
        sessionDidChange(to: snapshot)
    }

    /// Forgets the login but keeps the server.
    public func deactivate() {
        _ = state.replace(serverURL: nil, userId: nil, accessToken: nil)
        sessionDidChange(to: nil)
    }

    /// Like `deactivate()`, unless the login has changed since `session` was read.
    func deactivate(_ session: JellyfinSessionSnapshot) -> Bool {
        guard state.clear(ifEpochIs: session.epoch) else { return false }
        sessionDidChange(to: nil)
        return true
    }

    private func sessionDidChange(to snapshot: JellyfinSessionSnapshot?) {
        transport.clearCache()
        let (delegate, handler) = observers.withLock { ($0.delegate, $0.onSessionChange) }
        delegate?.didChangeSession(snapshot)
        handler?(snapshot)
    }

    public func clearCache() {
        transport.clearCache()
    }

    /// Reports an HTTP 401 that another loader received. Ignored unless `token` and `epoch` are still current.
    public func noteUnauthorized(forToken token: String, epoch: Int) {
        state.reportUnauthorized(token: token, epoch: epoch, requestID: UUID())
    }

    // MARK: - Requests

    /// - Throws: `JellyfinAPIError`, `JellyfinRequestError`, or `CancellationError` when the calling task is cancelled.
    public func send<R: JellyfinRequestType>(_ request: R) async throws -> R.ResponseType {
        try await send(request, as: session)
    }

    /// Sends `request` with the server and token of `session`, even when another login is current by now. Keeps the
    /// requests of one operation on the login that started it.
    /// - Parameter reportsUnauthorized: `false` when a 401 to `request` does not mean that the login was refused. It is
    ///   still thrown.
    func send<R: JellyfinRequestType>(
        _ request: R,
        as session: JellyfinSessionSnapshot,
        reportsUnauthorized: Bool = true,
    ) async throws -> R.ResponseType {
        guard let serverURL = session.serverURL else { throw JellyfinAPIError.invalidServerURL }
        let authorizer = JellyfinAuthInterceptor(
            metadata: metadata,
            accessToken: request.requiresAuth ? session.accessToken : nil,
            epoch: session.epoch,
            state: state,
            reportsUnauthorized: reportsUnauthorized,
        )
        do {
            return try await transport.send(request, to: serverURL, authorizer: authorizer)
        } catch let error as JellyfinAPIError {
            // Neither the path (it contains IDs) nor anything the server said is public.
            let (method, reason) = (request.method.rawValue, JellyfinLogRedactor.errorKind(error))
            logger.warning("\(method, privacy: .public) \(request.path, privacy: .private): \(reason, privacy: .public)")
            throw error
        }
    }
}

extension JellyfinTransport {
    func send<R: JellyfinRequestType>(
        _ request: R,
        to serverURL: URL,
        authorizer: JellyfinAuthInterceptor,
    ) async throws -> R.ResponseType {
        let (data, response) = try await answer(to: request, from: serverURL, authorizer: authorizer)
        return try value(of: request, data: data, response: response)
    }

    /// Any answer of the server, whatever its status. A redirect that leaves the server is an answer too.
    func answer(
        to request: some JellyfinRequestType,
        from serverURL: URL,
        authorizer: JellyfinAuthInterceptor,
    ) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        guard let scope = ServerScope(url: serverURL) else { throw JellyfinAPIError.invalidServerURL }
        let urlRequest = try request.asURLRequest(baseURL: serverURL, encoder: JellyfinJSON.encoder)
        // `asURLRequest` can be replaced, and the transport is about to attach the access token.
        guard let url = urlRequest.url, scope.contains(url) else { throw JellyfinAPIError.invalidServerURL }

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await self.data(for: urlRequest, authorizer: authorizer, scope: scope)
        } catch {
            let mapped = JellyfinAPIError(transport: error)
            if mapped == .cancelled || Task.isCancelled { throw CancellationError() }
            throw mapped
        }
        try Task.checkCancellation()
        return (data, response)
    }

    /// The one place that turns an answer into a value or an error.
    func value<R: JellyfinRequestType>(of request: R, data: Data, response: HTTPURLResponse) throws -> R.ResponseType {
        guard (200 ..< 300).contains(response.statusCode) else { throw JellyfinAPIError(response: response) }
        return try JellyfinJSON.decode(
            R.ResponseType.self,
            from: data,
            statusCode: response.statusCode,
            emptyResponseCodes: request.emptyResponseCodes,
        )
    }
}
