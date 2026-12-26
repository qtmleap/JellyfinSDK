import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import Testing

@MainActor
struct JellyfinQuickConnectModelTests {
    @Test func pollsUntilApprovedThenClosesTheSheet() async {
        let harness = Harness()
        await harness.provider.script(polls: [.success(.pending), .success(.authenticated(Fixtures.session()))])
        await harness.connect()
        await harness.model.startQuickConnect()?.value

        #expect(harness.model.quickConnect == nil)
        #expect(harness.host.sessionCount == 1)
        #expect(await harness.provider.pollCount == 2)
    }

    @Test(arguments: [
        Result<QuickConnectPollStatus, any Error>.success(.expired),
        .failure(JellyfinAPIError.notFound),
        .failure(JellyfinAPIError.quickConnectExpired),
    ])
    func expiryOffersANewCode(outcome: Result<QuickConnectPollStatus, any Error>) async {
        let harness = Harness()
        await harness.provider.script(initiations: [.success("111111"), .success("222222")])
        await harness.provider.script(polls: [outcome, .success(.authenticated(Fixtures.session()))])
        await harness.connect()
        await harness.model.startQuickConnect()?.value

        #expect(harness.model.quickConnect?.phase == .expired)
        #expect(harness.model.quickConnect?.canRetry == true)

        await harness.model.retryQuickConnect()?.value
        #expect(harness.host.sessionCount == 1)
        #expect(await harness.provider.initiateCount == 2)
    }

    @Test func stopsPollingAfterTheLimit() async {
        let harness = Harness(maxPolls: 3)
        await harness.connect()
        await harness.model.startQuickConnect()?.value

        #expect(harness.model.quickConnect?.phase == .expired)
        #expect(await harness.provider.pollCount == 3)
    }

    @Test func dismissingCancelsPolling() async {
        let gate = Gate()
        let harness = Harness { _ in await gate.pass() }
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()
        #expect(harness.model.quickConnect == JellyfinQuickConnectState(phase: .waiting, code: "123456"))

        harness.model.isQuickConnectPresented = false
        await gate.open()
        await task?.value

        #expect(harness.model.quickConnect == nil)
        #expect(harness.host.sessionCount == 0)
        #expect(await harness.provider.pollCount == 0)
    }

    @Test func toleratesABriefNetworkFailure() async {
        let harness = Harness()
        await harness.provider.script(polls: [
            .failure(JellyfinAPIError.timeout),
            .success(.authenticated(Fixtures.session())),
        ])
        await harness.connect()
        await harness.model.startQuickConnect()?.value

        #expect(harness.host.sessionCount == 1)
    }

    @Test func givesUpAfterRepeatedFailures() async {
        let harness = Harness(maxPolls: 10)
        await harness.provider.script(polls: [.failure(JellyfinAPIError.timeout)])
        await harness.connect()
        await harness.model.startQuickConnect()?.value

        #expect(harness.model.quickConnect?.canRetry == true)
        #expect(harness.model.quickConnect?.phase != .expired)
        #expect(await harness.provider.pollCount == 4)
    }

    @Test func disabledServerHidesQuickConnect() async {
        let harness = Harness()
        await harness.provider.script(initiations: [.failure(JellyfinAPIError.quickConnectDisabled)])
        await harness.connect()
        await harness.model.startQuickConnect()?.value

        #expect(harness.model.quickConnect?.canRetry == true)
        #expect(!harness.model.isQuickConnectAvailable)
        #expect(harness.model.retryQuickConnect() == nil)
    }

    @Test func hostFailureStaysInTheSheet() async {
        let harness = Harness()
        harness.host.error = JellyfinAPIError.forbidden
        await harness.provider.script(polls: [.success(.authenticated(Fixtures.session()))])
        await harness.connect()
        await harness.model.startQuickConnect()?.value

        #expect(harness.model.quickConnect?.canRetry == true)
        #expect(harness.model.errorMessage == nil)
        #expect(!harness.model.isFinalizing)
    }

    @Test func theSheetCannotBeDismissedWhileFinishing() async {
        let harness = Harness()
        let gate = Gate()
        harness.host.gate = gate
        await harness.provider.script(polls: [.success(.authenticated(Fixtures.session()))])
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()

        harness.model.dismissQuickConnect()
        #expect(harness.model.quickConnect?.phase == .finalizing)

        await gate.open()
        await task?.value
        #expect(!harness.host.wasCancelledWhileHandling)
        #expect(harness.model.quickConnect == nil)
    }

    @Test func copyingTheCodeShowsAToastThatGoesAway() async {
        let poll = Gate()
        let toast = Gate()
        let harness = Harness { duration in
            await (duration == Harness.toastDuration ? toast : poll).pass()
        }
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await poll.waitForArrival()

        let toastTask = harness.model.copyCode()
        #expect(harness.host.copied == ["123456"])
        #expect(harness.model.toastMessage != nil)

        await poll.open()
        await toast.open()
        await toastTask?.value
        #expect(harness.model.toastMessage == nil)

        harness.model.dismissQuickConnect()
        await task?.value
    }

    @Test func codeFormatting() {
        #expect(JellyfinQuickConnectState.grouped("123456") == "123 456")
        #expect(JellyfinQuickConnectState.grouped("1234") == "1234")
        #expect(JellyfinQuickConnectState.spoken("123") == "1 2 3")
    }
}
