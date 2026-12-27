import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import SwiftUI
import Testing

@MainActor
struct JellyfinLoginAccessibilityTests {
    // MARK: - Failures

    @Test func aFailedDiscoveryPointsAtTheAddress() async {
        let harness = Harness()
        await harness.provider.script(discoveries: [.failure(JellyfinAPIError.untrustedCertificate)])
        await harness.connect()
        #expect(harness.model.lastFailure == JellyfinLoginFailure(
            number: 1, message: JellyfinStrings.string("error.untrustedCertificate"), field: .server,
        ))
        #expect(harness.model.errorMessage == harness.model.lastFailure?.message)
    }

    /// The text does not change when the mistake is repeated, but it has to be spoken again.
    @Test func everyFailedSignInIsANewFailureAtThePassword() async {
        let harness = Harness()
        await harness.provider.script(authentications: [.failure(JellyfinAPIError.unauthorized)])
        await harness.connect()
        #expect(harness.model.lastFailure == nil)
        harness.model.username = "alice"
        await harness.model.signIn()?.value
        let first = harness.model.lastFailure
        await harness.model.signIn()?.value
        let second = harness.model.lastFailure

        #expect(first?.field == .password && second?.field == .password)
        #expect(first?.message == second?.message)
        #expect(first != second)
    }

    @Test func aCancelledRequestIsNoFailure() async {
        let harness = Harness()
        await harness.provider.script(discoveries: [.failure(CancellationError())])
        await harness.connect()
        #expect(harness.model.lastFailure == nil)
    }

    // MARK: - Quick Connect

    @Test func everyPhaseHasItsOwnAnnouncement() {
        let failed = JellyfinQuickConnectState(phase: .failed(message: "No server"))
        #expect(failed.announcement == "No server")
        let states = [
            JellyfinQuickConnectState(phase: .requesting), .init(phase: .waiting, code: "123456"),
            .init(phase: .finalizing), .init(phase: .expired), failed,
        ]
        #expect(Set(states.map(\.announcement)).count == states.count)
        #expect(states.allSatisfy { !$0.announcement.isEmpty })
    }

    @Test func theCodeIsAnnouncedDigitByDigit() throws {
        #expect(JellyfinQuickConnectState.spoken("123456") == "1 2 3 4 5 6")
        #expect(try Catalog.translations(of: "quickConnect.announcement %@").values.allSatisfy { $0.contains("%@") })
    }

    @Test func theSheetGrowsWithTheText() {
        #expect(JellyfinQuickConnectSheet.detents(for: .large) == [.medium, .large])
        #expect(JellyfinQuickConnectSheet.detents(for: .xxxLarge) == [.medium, .large])
        #expect(JellyfinQuickConnectSheet.detents(for: .accessibility1) == [.large])
    }

    // MARK: - Encryption

    private func reauthentication(_ address: String) throws -> JellyfinLoginConfiguration.Mode {
        try .reauthenticate(server: Fixtures.info(), serverURL: #require(URL(string: address)))
    }

    @Test(arguments: [("http://nas:8096", true), ("HTTP://nas:8096", true), ("https://nas:8096", false)])
    func anUnencryptedServerIsNotPresentedAsSafe(address: String, isUnencrypted: Bool) async throws {
        let known = try Harness(mode: reauthentication(address))
        #expect(known.model.isServerUnencrypted == isUnencrypted)

        let found = Harness()
        #expect(!found.model.isServerUnencrypted, "no server yet")
        let serverURL = try #require(URL(string: address))
        await found.provider.script(discoveries: [.success(DiscoveredServer(
            serverURL: serverURL, info: Fixtures.info(), quickConnectEnabled: false,
        ))])
        found.model.serverInput = address
        #expect(found.model.isDestinationUnencrypted == isUnencrypted)
        await found.model.connect()?.value
        #expect(found.model.isServerUnencrypted == isUnencrypted)
    }

    /// Green means safe, so it must not appear anywhere on the screen.
    @Test(arguments: [("http://nas:8096", false), ("https://nas:8096", true)])
    func onlyAnEncryptedServerGetsTheGreenCheckmark(address: String, expected: Bool) throws {
        let configuration = try JellyfinLoginConfiguration(
            appName: "Test", accentColor: .gray, mode: reauthentication(address),
        ) { _ in }
        let view = JellyfinLoginView(configuration: configuration, provider: StubAuthProvider()) { Color.gray }
        let bitmap = try #require(snapshot(view))
        let green = bitmap.count { $0.green > $0.red + 80 && $0.green > $0.blue + 60 }
        let orange = bitmap.count { $0.red > 200 && $0.green > 90 && $0.green < 190 && $0.blue < 90 }
        #expect((green > 20) == expected, "\(green) green pixels")
        #expect((orange > 20) == !expected, "\(orange) orange pixels")
    }

    @Test(arguments: [
        ("login.server.unencrypted", "Unencrypted HTTP", "暗号化されていない接続"),
    ])
    func theWarningIsTranslated(key: String, english: String, japanese: String) throws {
        #expect(try Catalog.translations(of: key) == ["en": english, "ja": japanese])
    }
}
