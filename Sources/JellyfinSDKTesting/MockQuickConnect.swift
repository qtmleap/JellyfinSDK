import Foundation
import JellyfinSDK
import os

/// The server's side of Quick Connect as a fixed sequence of answers, and a clock that does not wait.
public final class MockQuickConnect: Sendable {
    public enum Step: Sendable, Equatable {
        case pending
        case approved
        case expired
        case failure(JellyfinAPIError)
    }

    private struct State {
        var steps: [Step]
        var codes: [String]
        var initiatedCount = 0
        var sleeps: [Duration] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    /// - Parameters:
    ///   - steps: One answer per poll. The last one repeats.
    ///   - codes: One code per request. The last one repeats.
    public init(steps: [Step] = [.approved], codes: [String] = ["123456"]) {
        state = OSAllocatedUnfairLock(initialState: State(steps: steps, codes: codes))
    }

    public var initiatedCount: Int {
        state.withLock { $0.initiatedCount }
    }

    /// The pauses requested through `sleep`.
    public var sleeps: [Duration] {
        state.withLock { $0.sleeps }
    }

    /// Pass it where the code under test waits between polls. Returns at once unless the task is cancelled.
    public var sleep: @Sendable (Duration) async throws -> Void {
        { [state] duration in
            try Task.checkCancellation()
            state.withLock { $0.sleeps.append(duration) }
            await Task.yield()
        }
    }

    public func initiate(serverURL: URL) throws -> QuickConnectSession {
        state.withLock {
            $0.initiatedCount += 1
            let code = Self.next(&$0.codes) ?? "123456"
            return QuickConnectSession(secret: "mock-secret-\($0.initiatedCount)", code: code, serverURL: serverURL)
        }
    }

    public func poll(_ session: QuickConnectSession, serverInfo: PublicServerInfo?) throws -> QuickConnectPollStatus {
        switch state.withLock({ Self.next(&$0.steps) }) ?? .pending {
            case .pending: .pending
            case .approved: .authenticated(.mock(serverURL: session.serverURL, serverInfo: serverInfo))
            case .expired: .expired
            case let .failure(error): throw error
        }
    }

    private static func next<Element>(_ elements: inout [Element]) -> Element? {
        elements.count > 1 ? elements.removeFirst() : elements.first
    }
}
