import Testing

/// Holds callers until `open()`, and lets a test wait for one to arrive. Holding ignores task cancellation
/// on purpose, so tests prove that stale results are discarded rather than merely never produced.
///
/// Waiting for an arrival does end: when the test is cancelled, or after a timeout. Both open the gate, so
/// that a broken model fails the test instead of blocking it.
actor Gate {
    private var blocked: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [Int: CheckedContinuation<Bool, Never>] = [:]
    private var lastID = 0
    private var isOpen = false

    var isAwaited: Bool {
        !arrivals.isEmpty
    }

    func pass() async {
        guard !isOpen else { return }
        for arrival in arrivals.values {
            arrival.resume(returning: true)
        }
        arrivals = [:]
        await withCheckedContinuation { blocked.append($0) }
    }

    /// Fails the test if nobody arrives.
    func waitForArrival(sourceLocation: SourceLocation = #_sourceLocation) async {
        // Far more than a busy machine needs.
        if await !hasArrival(within: .seconds(30)) {
            Issue.record("Nobody arrived at the gate", sourceLocation: sourceLocation)
        }
    }

    /// - Returns: `false` after a timeout or cancellation. The gate is open then.
    func hasArrival(within timeout: Duration) async -> Bool {
        guard blocked.isEmpty else { return true }
        // Nobody is held any more, so waiting would be in vain.
        guard !isOpen else { return false }
        lastID += 1
        let id = lastID
        let timer = Task {
            try await Task.sleep(for: timeout)
            giveUp(id)
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                arrivals[id] = continuation
                if Task.isCancelled { giveUp(id) }
            }
        } onCancel: {
            Task { await self.giveUp(id) }
        }
    }

    func open() {
        isOpen = true
        for continuation in blocked {
            continuation.resume()
        }
        blocked = []
    }

    private func giveUp(_ id: Int) {
        guard let arrival = arrivals.removeValue(forKey: id) else { return }
        open()
        arrival.resume(returning: false)
    }
}

@Suite(.timeLimit(.minutes(1)))
struct GateTests {
    private let gate = Gate()

    @Test func aMissingArrivalEndsTheWaitAndOpensTheGate() async {
        #expect(await !gate.hasArrival(within: .milliseconds(20)))
        await gate.pass()
        #expect(await !gate.hasArrival(within: .seconds(50)))
    }

    @Test(arguments: [true, false])
    func cancellationEndsTheWait(isWaiting: Bool) async throws {
        let clock = ContinuousClock()
        let start = clock.now
        let waiter = Task { await gate.hasArrival(within: .seconds(50)) }
        while isWaiting, await !gate.isAwaited {
            try await Task.sleep(for: .milliseconds(1))
        }
        waiter.cancel()
        #expect(await !waiter.value)
        await gate.pass()
        #expect(clock.now - start < .seconds(40), "ended by the timeout")
    }

    @Test func holdingIgnoresCancellation() async {
        let caller = Task {
            await gate.pass()
            return Task.isCancelled
        }
        #expect(await gate.hasArrival(within: .seconds(30)))
        caller.cancel()
        #expect(await gate.hasArrival(within: .zero), "still held")
        await gate.open()
        #expect(await caller.value)
    }
}
