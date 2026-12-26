import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import Testing

/// Answers that arrive after the attempt they belong to was abandoned.
@MainActor
struct JellyfinQuickConnectRaceTests {
    @Test(arguments: [
        Result<QuickConnectPollStatus, any Error>.success(.authenticated(Fixtures.session())),
        .success(.expired),
        .failure(JellyfinAPIError.quickConnectDisabled),
    ])
    func aStalePollAnswerIsIgnoredAfterReopening(outcome: Result<QuickConnectPollStatus, any Error>) async {
        let harness = Harness()
        let stale = Gate()
        let fresh = Gate()
        await harness.provider.script(initiations: [.success("111111"), .success("222222")])
        await harness.provider.script(polls: [outcome, .success(.pending)])
        await harness.provider.hold(pollsOf: "secret-1", at: stale)
        await harness.provider.hold(pollsOf: "secret-2", at: fresh)
        await harness.connect()
        let first = harness.model.startQuickConnect()
        await stale.waitForArrival()

        harness.model.dismissQuickConnect()
        let second = harness.model.startQuickConnect()
        await fresh.waitForArrival()
        await stale.open()
        await first?.value

        #expect(harness.host.sessionCount == 0)
        #expect(harness.model.quickConnect == JellyfinQuickConnectState(phase: .waiting, code: "222222"))
        #expect(harness.model.isQuickConnectAvailable)

        harness.model.dismissQuickConnect()
        await fresh.open()
        await second?.value
    }

    @Test func aStaleCodeIsIgnoredAfterReopening() async {
        let harness = Harness()
        let stale = Gate()
        let fresh = Gate()
        await harness.provider.script(initiations: [.success("111111"), .success("222222")])
        await harness.provider.hold(initiation: 1, at: stale)
        await harness.provider.hold(pollsOf: "secret-2", at: fresh)
        await harness.connect()
        let first = harness.model.startQuickConnect()
        await stale.waitForArrival()

        harness.model.dismissQuickConnect()
        let second = harness.model.startQuickConnect()
        await fresh.waitForArrival()
        await stale.open()
        await first?.value

        #expect(harness.model.quickConnect == JellyfinQuickConnectState(phase: .waiting, code: "222222"))
        #expect(await harness.provider.pollCount == 1)

        harness.model.dismissQuickConnect()
        await fresh.open()
        await second?.value
    }

    @Test func changingServerWhilePollingNeverSignsIn() async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.script(polls: [.success(.authenticated(Fixtures.session()))])
        await harness.provider.hold(pollsOf: "secret-1", at: gate)
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()

        harness.model.changeServer()

        #expect(harness.model.step == .server)
        #expect(!harness.model.isQuickConnectPresented)
        #expect(!harness.model.isBusy)

        await gate.open()
        await task?.value
        #expect(harness.host.sessionCount == 0)
        #expect(harness.model.quickConnect == nil)
        #expect(harness.model.errorMessage == nil)
    }

    @Test func anAnswerFromThePreviousServerIsIgnoredAfterRediscovery() async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.script(polls: [.success(.authenticated(Fixtures.session()))])
        await harness.provider.hold(pollsOf: "secret-1", at: gate)
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()

        harness.model.changeServer()
        await harness.connect()
        await gate.open()
        await task?.value

        #expect(harness.model.step == .signIn)
        #expect(harness.model.quickConnect == nil)
        #expect(harness.host.sessionCount == 0)
    }

    @Test func changingServerWhileRequestingACodeClosesTheSheetForGood() async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.hold(initiation: 1, at: gate)
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()

        harness.model.changeServer()
        await gate.open()
        await task?.value

        #expect(harness.model.step == .server)
        #expect(harness.model.quickConnect == nil)
        #expect(await harness.provider.pollCount == 0)
        #expect(harness.host.sessionCount == 0)
    }

    @Test func theServerCannotBeChangedWhileTheHostFinishes() async {
        let harness = Harness()
        let gate = Gate()
        harness.host.gate = gate
        await harness.provider.script(polls: [.success(.authenticated(Fixtures.session()))])
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()

        harness.model.changeServer()

        #expect(harness.model.step == .signIn)
        #expect(harness.model.quickConnect?.phase == .finalizing)
        await gate.open()
        await task?.value
        #expect(!harness.host.wasCancelledWhileHandling)
    }

    @Test func passwordSignInIsIgnoredWhileQuickConnectIsActive() async {
        let harness = Harness()
        let initiation = Gate()
        let poll = Gate()
        await harness.provider.hold(initiation: 1, at: initiation)
        await harness.provider.hold(pollsOf: "secret-1", at: poll)
        await harness.connect()
        harness.model.username = "alice"
        let task = harness.model.startQuickConnect()

        await initiation.waitForArrival()
        #expect(harness.model.quickConnect?.phase == .requesting)
        #expect(!harness.model.canSignIn)
        #expect(harness.model.signIn() == nil)

        await initiation.open()
        await poll.waitForArrival()
        #expect(harness.model.quickConnect?.phase == .waiting)
        #expect(!harness.model.canSignIn)
        #expect(harness.model.signIn() == nil)
        #expect(await harness.provider.credentials.isEmpty)

        harness.model.dismissQuickConnect()
        #expect(harness.model.canSignIn)
        await poll.open()
        await task?.value
    }

    @Test func quickConnectCannotStartOrRetryDuringPasswordSignIn() async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.script(initiations: [.failure(JellyfinAPIError.timeout)])
        await harness.provider.hold(authentication: gate)
        await harness.connect()
        harness.model.username = "alice"
        await harness.model.startQuickConnect()?.value
        #expect(harness.model.quickConnect?.canRetry == true)

        let task = harness.model.signIn()
        await gate.waitForArrival()

        #expect(harness.model.retryQuickConnect() == nil)
        harness.model.dismissQuickConnect()
        #expect(harness.model.startQuickConnect() == nil)
        #expect(await harness.provider.initiateCount == 1)

        await gate.open()
        await task?.value
        #expect(harness.host.sessionCount == 1)
    }
}
