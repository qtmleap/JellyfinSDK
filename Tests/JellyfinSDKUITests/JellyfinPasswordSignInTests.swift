import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import Testing

private struct HostFailure: LocalizedError {
    var errorDescription: String? { "Could not save" }
}

@MainActor
struct JellyfinPasswordSignInTests {
    private func ready(_ harness: Harness) async {
        await harness.connect()
        harness.model.username = " alice "
        harness.model.password = "secret"
    }

    @Test func successHandsTheSessionToTheHostOnce() async {
        let harness = Harness()
        await ready(harness)
        await harness.model.signIn()?.value

        #expect(harness.host.sessionCount == 1)
        #expect(harness.model.password.isEmpty)
        #expect(harness.model.errorMessage == nil)
        #expect(!harness.model.isBusy)
        #expect(await harness.provider.credentials == [.init(username: "alice", password: "secret")])
    }

    @Test func emptyPasswordIsAllowedButEmptyUsernameIsNot() async {
        let harness = Harness()
        await harness.connect()
        #expect(!harness.model.canSignIn)
        #expect(harness.model.signIn() == nil)
        harness.model.username = "alice"
        #expect(harness.model.canSignIn)
    }

    @Test func rejectedCredentialsShowAnErrorAndKeepTheInput() async {
        let harness = Harness()
        await harness.provider.script(authentications: [.failure(JellyfinAPIError.unauthorized)])
        await ready(harness)
        await harness.model.signIn()?.value

        #expect(harness.model.errorMessage != nil)
        #expect(harness.model.password == "secret")
        #expect(harness.host.sessionCount == 0)
        #expect(!harness.model.isSigningIn)
    }

    @Test func hostFailureIsShownAndCanBeRetried() async {
        let harness = Harness()
        harness.host.error = HostFailure()
        await ready(harness)
        await harness.model.signIn()?.value

        #expect(harness.model.errorMessage == "Could not save")
        #expect(!harness.model.isFinalizing)
        #expect(harness.model.canSignIn)
    }

    @Test func cancellationIsNotReportedAsAnError() async {
        let harness = Harness()
        await harness.provider.script(authentications: [.failure(JellyfinAPIError.cancelled)])
        await ready(harness)
        await harness.model.signIn()?.value

        #expect(harness.model.errorMessage == nil)
        #expect(!harness.model.isSigningIn)
    }

    @Test func leavingDuringAuthenticationNeverReachesTheHost() async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.hold(authentication: gate)
        await ready(harness)
        let task = harness.model.signIn()
        await gate.waitForArrival()

        harness.model.cancel()
        await gate.open()
        await task?.value

        #expect(harness.host.sessionCount == 0)
        #expect(!harness.model.isBusy)
        #expect(harness.model.password.isEmpty)
    }

    @Test func leavingDoesNotCancelTheHostWhileItFinishes() async {
        let harness = Harness()
        let gate = Gate()
        harness.host.gate = gate
        await ready(harness)
        let task = harness.model.signIn()
        await gate.waitForArrival()
        #expect(harness.model.isFinalizing)

        harness.model.cancel()
        await gate.open()
        await task?.value

        #expect(!harness.host.wasCancelledWhileHandling)
        #expect(!harness.model.isFinalizing)
    }
}
