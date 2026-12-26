import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import Testing

@MainActor
struct JellyfinLoginModelTests {
    @Test func startsOnServerStepAndAdvancesAfterDiscovery() async {
        let harness = Harness()
        #expect(harness.model.step == .server)
        #expect(!harness.model.canContinue)

        harness.model.serverInput = "  jellyfin.example.com  "
        #expect(harness.model.canContinue)
        await harness.model.connect()?.value

        #expect(harness.model.step == .signIn)
        #expect(harness.model.discoveredServer?.info.serverName == "Home")
        #expect(!harness.model.isConnecting)
        #expect(await harness.provider.discoveredInputs == ["jellyfin.example.com"])
    }

    @Test func invalidInputCannotContinue() {
        let harness = Harness()
        harness.model.serverInput = "javascript:alert(1)"
        #expect(harness.model.hasInvalidServerInput)
        #expect(!harness.model.canContinue)
        #expect(harness.model.connect() == nil)
    }

    @Test func editingServerClearsTheError() async {
        let harness = Harness()
        await harness.provider.script(discoveries: [.failure(JellyfinAPIError.timeout)])
        await harness.connect()
        #expect(harness.model.step == .server)
        #expect(harness.model.errorMessage != nil)

        harness.model.serverInput = "other.example.com"
        #expect(harness.model.errorMessage == nil)
    }

    @Test func editingServerDiscardsTheStaleDiscovery() async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.hold(discovery: gate)
        harness.model.serverInput = "old.example.com"
        let task = harness.model.connect()
        await gate.waitForArrival()

        harness.model.serverInput = "new.example.com"
        #expect(!harness.model.isConnecting)
        await gate.open()
        await task?.value

        #expect(harness.model.step == .server)
        #expect(harness.model.discoveredServer == nil)
        #expect(harness.model.errorMessage == nil)
    }

    @Test func changingServerReturnsToStepOneAndDropsThePassword() async {
        let harness = Harness()
        await harness.connect()
        harness.model.password = "secret"

        harness.model.changeServer()

        #expect(harness.model.step == .server)
        #expect(harness.model.password.isEmpty)
        #expect(harness.model.discoveredServer == nil)
        #expect(harness.model.serverInput == "jellyfin.example.com")
    }

    @Test func reauthenticationStartsOnTheLockedSignInStep() {
        let harness = Harness(
            mode: .reauthenticate(
                server: Fixtures.info(),
                serverURL: Fixtures.serverURL,
                username: "alice",
                expiredMessage: "Expired",
            ),
        )

        #expect(harness.model.step == .signIn)
        #expect(harness.model.username == "alice")
        #expect(harness.model.expiredMessage == "Expired")
        #expect(harness.model.isServerLocked)
        #expect(harness.model.canSignIn)
        harness.model.changeServer()
        #expect(harness.model.step == .signIn)
    }

    @Test func unlockedReauthenticationCanChangeServer() {
        let harness = Harness(
            mode: .reauthenticate(server: Fixtures.info(), serverURL: Fixtures.serverURL, locksServer: false),
        )
        harness.model.changeServer()
        #expect(harness.model.step == .server)
        #expect(harness.model.serverInput == Fixtures.serverURL.absoluteString)
    }

    @Test func changingServerDropsEverythingFromTheExpiredAccount() async {
        let harness = Harness(
            mode: .reauthenticate(
                server: Fixtures.info(),
                serverURL: Fixtures.serverURL,
                username: "alice",
                expiredMessage: "Expired",
                locksServer: false,
            ),
        )
        await harness.provider.script(authentications: [.failure(JellyfinAPIError.unauthorized)])
        harness.model.password = "old"
        await harness.model.signIn()?.value
        #expect(harness.model.errorMessage != nil)

        harness.model.changeServer()

        #expect(harness.model.username.isEmpty)
        #expect(harness.model.password.isEmpty)
        #expect(harness.model.errorMessage == nil)
        #expect(harness.model.expiredMessage == nil)

        // Nor does any of it come back on the next server.
        harness.model.serverInput = "other.example.com"
        await harness.model.connect()?.value
        #expect(harness.model.step == .signIn)
        #expect(harness.model.username.isEmpty)
        #expect(harness.model.expiredMessage == nil)
        #expect(!harness.model.canSignIn)
    }
}
