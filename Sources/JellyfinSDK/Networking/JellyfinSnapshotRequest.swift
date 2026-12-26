import Foundation

/// Sends requests with a fixed server and token instead of the client's current login. A slow answer can therefore
/// neither observe nor change the active session, and its token is never sent to another server.
struct JellyfinSnapshotRequest {
    let serverURL: URL
    let accessToken: String?
    let metadata: any JellyfinDeviceMetadataProvider
    let transport: any JellyfinTransport

    func send<R: JellyfinRequestType>(_ request: R) async throws -> R.ResponseType {
        let authorizer = JellyfinAuthInterceptor(
            metadata: metadata,
            accessToken: request.requiresAuth ? accessToken : nil,
        )
        return try await transport.send(request, to: serverURL, authorizer: authorizer)
    }
}
