import Foundation
@testable import JellyfinSDK
import Testing

struct JellyfinSessionDescriptionStressTests {
    private struct Holder<Value> {
        let value: Value
        let values: [String: Value]
    }

    /// Every way a value ends up in a log line, except reflection.
    private func texts(_ value: some CustomStringConvertible & CustomDebugStringConvertible) -> [String] {
        let holder = Holder(value: value, values: ["key": value])
        return [
            value.description, value.debugDescription, "\(value)", String(describing: value), String(reflecting: value),
            "\([value])", "\(Optional(value) as Any)", "\(["key": value])", "\((1, value))", "\(holder)",
            String(reflecting: holder), String(format: "%@", "\(value)"), "\(Result<Any, any Error>.success(value))",
        ]
    }

    @Test(arguments: ["SECRET", "SECRET \"TAIL\"", "SECRET\nTAIL", "REDACTED SECRET", "SECRET)"])
    func secretsAreNeverDescribed(secret: String) {
        let info = PublicServerInfo(id: "sid", serverName: "Home", version: "10.11.0")
        let session = AuthenticatedSession(account: account("u"), accessToken: secret, serverInfo: info, sessionId: "session")
        let quickConnect = QuickConnectSession(
            secret: secret, code: "123456", serverURL: url("https://a.example"), dateAdded: Date(timeIntervalSince1970: 0),
        )
        let status = QuickConnectPollStatus.authenticated(session)
        let sessionTexts = texts(session) + ["\(status)", String(reflecting: status), "\([status])"]
        let expectations = sessionTexts.map { ($0, session.account.accountKey) } + texts(quickConnect).map { ($0, "123456") }
        for (text, metadata) in expectations {
            #expect(!text.contains("SECRET") && !text.contains("TAIL"), "\(text)")
            #expect(text.contains("<REDACTED>") && text.contains(metadata), "\(text)")
            // Redacting such a line again costs none of the rest, and a third time changes nothing.
            let redacted = JellyfinLogRedactor.redactedText(text)
            #expect(redacted == text.replacing("<REDACTED>", with: "REDACTED"))
            #expect(JellyfinLogRedactor.redactedText(redacted) == redacted)
        }
    }

    /// An empty token must look the same, so that a log does not tell whether there is one.
    @Test func descriptionDoesNotDependOnTheSecret() {
        let sessions = ["", "a", "SECRET"].map { AuthenticatedSession(account: account("u"), accessToken: $0) }
        let requests = ["", "a", "SECRET"].map {
            QuickConnectSession(secret: $0, code: "1", serverURL: url("https://a.example"))
        }
        #expect(Set(sessions.map(\.description)).count == 1 && Set(sessions.map(\.debugDescription)).count == 1)
        #expect(Set(requests.map(\.description)).count == 1 && Set(requests.map(\.debugDescription)).count == 1)
    }
}
