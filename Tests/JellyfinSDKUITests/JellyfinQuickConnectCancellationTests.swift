import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import Testing

/// Cancels the task that `startQuickConnect()` returns, instead of calling `dismissQuickConnect()`.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct JellyfinQuickConnectCancellationTests {
    private func expectIdle(_ harness: Harness, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(harness.model.quickConnect == nil, sourceLocation: sourceLocation)
        #expect(!harness.model.isBusy, sourceLocation: sourceLocation)
        #expect(harness.model.errorMessage == nil, sourceLocation: sourceLocation)
        #expect(harness.host.sessionCount == 0, sourceLocation: sourceLocation)
    }

    /// Whatever the request answers after the cancellation.
    @Test(arguments: [
        Result<String, any Error>.success("123456"), .failure(CancellationError()), .failure(JellyfinAPIError.timeout),
    ])
    func whileRequestingTheCode(outcome: Result<String, any Error>) async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.script(initiations: [outcome])
        await harness.provider.hold(initiation: 1, at: gate)
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()

        task?.cancel()
        await gate.open()
        await task?.value

        expectIdle(harness)
        #expect(await harness.provider.pollCount == 0)
    }

    @Test(arguments: [
        Result<QuickConnectPollStatus, any Error>.success(.pending), .success(.expired),
        .success(.authenticated(Fixtures.session())), .failure(JellyfinAPIError.timeout), .failure(JellyfinAPIError.forbidden),
    ])
    func whilePolling(outcome: Result<QuickConnectPollStatus, any Error>) async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.script(polls: [outcome])
        await harness.provider.hold(pollsOf: "secret-1", at: gate)
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()

        task?.cancel()
        await gate.open()
        await task?.value

        expectIdle(harness)
        #expect(await harness.provider.pollCount == 1)
    }

    @Test func whileWaitingBetweenPolls() async {
        let gate = Gate()
        let harness = Harness { _ in
            await gate.pass()
            try Task.checkCancellation()
        }
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()

        task?.cancel()
        await gate.open()
        await task?.value

        expectIdle(harness)
    }

    /// The gate stays closed: a request that ignores the cancellation does not keep the screen busy.
    @Test func theSheetClosesBeforeTheRequestEnds() async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.hold(pollsOf: "secret-1", at: gate)
        await harness.connect()
        harness.model.username = "alice"
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()

        task?.cancel()
        while harness.model.quickConnect != nil, !Task.isCancelled {
            await Task.yield()
        }
        expectIdle(harness)
        #expect(harness.model.canSignIn)

        // A new attempt is not disturbed by the end of the old one.
        let fresh = Gate()
        await harness.provider.hold(pollsOf: "secret-2", at: fresh)
        let second = harness.model.startQuickConnect()
        await fresh.waitForArrival()
        await gate.open()
        await task?.value
        #expect(harness.model.quickConnect == JellyfinQuickConnectState(phase: .waiting, code: "123456"))

        harness.model.dismissQuickConnect()
        await fresh.open()
        await second?.value
    }

    /// The login was approved, so the host finishes and its outcome counts.
    @Test(arguments: [true, false])
    func whileTheHostFinishes(succeeds: Bool) async {
        let harness = Harness()
        let gate = Gate()
        harness.host.gate = gate
        harness.host.error = succeeds ? nil : JellyfinAPIError.forbidden
        await harness.provider.script(polls: [.success(.authenticated(Fixtures.session()))])
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()

        task?.cancel()
        await Task.yield()
        #expect(harness.model.quickConnect?.phase == .finalizing)
        await gate.open()
        await task?.value

        #expect(harness.host.sessionCount == 1)
        #expect(!harness.host.wasCancelledWhileHandling)
        #expect(harness.host.completedCount == (succeeds ? 1 : 0))
        #expect(!harness.model.isBusy)
        #expect((harness.model.quickConnect == nil) == succeeds)
        #expect(succeeds || harness.model.quickConnect?.canRetry == true)
    }

    @Test func aPasswordSignInFinishesToo() async {
        let harness = Harness()
        let gate = Gate()
        harness.host.gate = gate
        await harness.connect()
        harness.model.username = "alice"
        let task = harness.model.signIn()
        await gate.waitForArrival()

        task?.cancel()
        await gate.open()
        await task?.value

        #expect(harness.host.completedCount == 1)
        #expect(harness.model.errorMessage == nil)
        #expect(!harness.model.isBusy)
    }

    @Test func aFinishedAttemptKeepsItsOutcome() async {
        let harness = Harness(maxPolls: 0)
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await task?.value
        task?.cancel()
        await Task.yield()
        #expect(harness.model.quickConnect?.phase == .expired)
    }
}
