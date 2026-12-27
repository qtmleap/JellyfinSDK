import Alamofire
import Foundation
import os

/// Adds the authentication headers of one login to one request, and notices when the server refuses that login.
///
/// Immutable: a request keeps the login it was created for, even when another account is selected before it is sent.
public final class JellyfinAuthInterceptor: RequestInterceptor {
    private let metadata: any JellyfinDeviceMetadataProvider
    private let accessToken: String?
    private let epoch: Int
    /// `nil` for requests outside of the client's session, whose 401 says nothing about it.
    private let state: JellyfinSessionState?
    /// `false` for an endpoint that answers 401 for reasons other than the login.
    private let reportsUnauthorized: Bool

    init(
        metadata: any JellyfinDeviceMetadataProvider,
        accessToken: String?,
        epoch: Int = 0,
        state: JellyfinSessionState? = nil,
        reportsUnauthorized: Bool = true,
    ) {
        self.metadata = metadata
        self.accessToken = accessToken.nonEmpty
        self.epoch = epoch
        self.state = state
        self.reportsUnauthorized = reportsUnauthorized
    }

    /// Whether the login of this request is still the client's current one.
    var isCurrent: Bool {
        state?.snapshot.epoch == epoch
    }

    // MARK: - For Transports

    public func authorized(_ request: URLRequest) -> URLRequest {
        var request = request
        request.setValue(metadata.authorizationHeader(accessToken: accessToken), forHTTPHeaderField: "Authorization")
        request.setValue(metadata.userAgent, forHTTPHeaderField: "User-Agent")
        if request.value(forHTTPHeaderField: "Accept") == nil {
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        }
        return request
    }

    /// - Parameters:
    ///   - request: The request as it was sent. Not needed to tell whether it carried a token: this object added it.
    ///   - requestID: Identifies the request, because one answer may be reported more than once.
    public func didReceive(statusCode: Int, for _: URLRequest?, requestID: UUID) {
        // A 401 to an anonymous request says nothing about the session.
        guard reportsUnauthorized, statusCode == 401, let accessToken else { return }
        state?.reportUnauthorized(token: accessToken, epoch: epoch, requestID: requestID)
    }

    // MARK: - RequestInterceptor

    public func adapt(
        _ urlRequest: URLRequest,
        for _: Session,
        completion: @escaping @Sendable (Result<URLRequest, any Error>) -> Void,
    ) {
        completion(.success(authorized(urlRequest)))
    }

    /// Never retries. Alamofire asks after validation and again after serialization.
    public func retry(
        _ request: Request,
        for _: Session,
        dueTo _: any Error,
        completion: @escaping @Sendable (RetryResult) -> Void,
    ) {
        if let statusCode = request.response?.statusCode {
            didReceive(statusCode: statusCode, for: request.request, requestID: request.id)
        }
        completion(.doNotRetry)
    }
}

/// Remembers the most recent `capacity` IDs.
struct RecentIDs {
    let capacity: Int
    private(set) var ids: [UUID] = []

    /// Returns `false` when `id` is still remembered.
    mutating func insert(_ id: UUID) -> Bool {
        guard !ids.contains(id) else { return false }
        if ids.count >= capacity { ids.removeFirst() }
        ids.append(id)
        return true
    }
}

/// The client's current login, shared with its requests.
final class JellyfinSessionState: Sendable {
    private struct Storage {
        var snapshot: JellyfinSessionSnapshot
        var onUnauthorized: (@Sendable (JellyfinUnauthorizedContext) -> Void)?
        var reported = RecentIDs(capacity: 64)
    }

    private let storage: OSAllocatedUnfairLock<Storage>

    init(snapshot: JellyfinSessionSnapshot) {
        storage = OSAllocatedUnfairLock(initialState: Storage(snapshot: snapshot))
    }

    var snapshot: JellyfinSessionSnapshot {
        storage.withLock { $0.snapshot }
    }

    /// Replaces the login and starts a new epoch. Keeps the server when `serverURL` is `nil`.
    func replace(serverURL: URL?, userId: String?, accessToken: String?) -> JellyfinSessionSnapshot {
        storage.withLock {
            $0.snapshot = JellyfinSessionSnapshot(
                serverURL: serverURL ?? $0.snapshot.serverURL,
                userId: userId,
                accessToken: accessToken,
                epoch: $0.snapshot.epoch + 1,
            )
            return $0.snapshot
        }
    }

    /// Forgets the login but keeps the server.
    /// - Returns: `false`, without a change, when another login has begun since `epoch`.
    func clear(ifEpochIs epoch: Int) -> Bool {
        storage.withLock {
            guard $0.snapshot.epoch == epoch else { return false }
            $0.snapshot = JellyfinSessionSnapshot(
                serverURL: $0.snapshot.serverURL, userId: nil, accessToken: nil, epoch: epoch + 1,
            )
            return true
        }
    }

    func setOnUnauthorized(_ handler: @escaping @Sendable (JellyfinUnauthorizedContext) -> Void) {
        storage.withLock { $0.onUnauthorized = handler }
    }

    /// Ignores refusals of an earlier login: they must not sign out the account selected since.
    func reportUnauthorized(token: String, epoch: Int, requestID: UUID) {
        let report = storage.withLock { storage -> (@Sendable () -> Void)? in
            let snapshot = storage.snapshot
            guard snapshot.epoch == epoch, snapshot.accessToken == token, storage.reported.insert(requestID),
                  let handler = storage.onUnauthorized
            else { return nil }
            let context = JellyfinUnauthorizedContext(
                serverURL: snapshot.serverURL, userId: snapshot.userId, epoch: epoch,
            )
            return { handler(context) }
        }
        // Outside of the lock, because the handler usually signs out.
        report?()
    }
}
