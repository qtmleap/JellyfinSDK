import Testing

/// Holds requests back until all of them are on their way. Every wait ends: with the requests, when the task is cancelled,
/// or after a timeout. The last two let all requests go, so that a broken client fails the test instead of blocking it.
actor RequestGate {
    private struct Watcher {
        let count: Int
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var isOpen = false
    private var lastID = 0
    private var held: [Int: CheckedContinuation<Void, Never>] = [:]
    private var watchers: [Int: Watcher] = [:]

    var isWatched: Bool {
        !watchers.isEmpty
    }

    func pass() async {
        guard !isOpen else { return }
        let id = nextID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Cancelled before it was held: the handler has already run or will find nothing.
                guard !Task.isCancelled else { return continuation.resume() }
                held[id] = continuation
                for (id, watcher) in watchers where held.count >= watcher.count {
                    watchers[id] = nil
                    watcher.continuation.resume(returning: true)
                }
            }
        } onCancel: {
            Task { await self.release(id) }
        }
    }

    /// Fails the test if the requests do not arrive.
    func waitUntilHolding(_ count: Int, sourceLocation: SourceLocation = #_sourceLocation) async {
        // Far more than a busy machine needs, and less than the time limit of the suites.
        if await !holds(count, within: .seconds(30)) {
            Issue.record("Fewer than \(count) requests arrived", sourceLocation: sourceLocation)
        }
    }

    /// - Returns: `false` after a timeout or cancellation. The gate is open then.
    func holds(_ count: Int, within timeout: Duration) async -> Bool {
        guard held.count < count else { return true }
        guard !isOpen else { return false }
        let id = nextID()
        let timer = Task {
            try await Task.sleep(for: timeout)
            giveUp(id)
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                watchers[id] = Watcher(count: count, continuation: continuation)
                if Task.isCancelled { giveUp(id) }
            }
        } onCancel: {
            Task { await self.giveUp(id) }
        }
    }

    func open() {
        isOpen = true
        held.values.forEach { $0.resume() }
        held = [:]
    }

    private func nextID() -> Int {
        lastID += 1
        return lastID
    }

    private func release(_ id: Int) {
        held.removeValue(forKey: id)?.resume()
    }

    private func giveUp(_ id: Int) {
        guard let watcher = watchers.removeValue(forKey: id) else { return }
        open()
        watcher.continuation.resume(returning: false)
    }
}

@Suite(.timeLimit(.minutes(1)))
struct RequestGateTests {
    private let gate = RequestGate()

    @Test func missingRequestsEndTheWaitAndReleaseTheOthers() async {
        async let request: Void = gate.pass()
        #expect(await gate.holds(1, within: .seconds(30)))
        #expect(await !gate.holds(2, within: .milliseconds(20)))
        await request
        await gate.pass()
    }

    @Test(arguments: [true, false])
    func cancellationEndsTheWait(isWaiting: Bool) async throws {
        let clock = ContinuousClock()
        let start = clock.now
        let request = Task { await gate.pass() }
        let watcher = Task { await gate.holds(2, within: .seconds(50)) }
        while isWaiting, await !gate.isWatched {
            try await Task.sleep(for: .milliseconds(1))
        }
        watcher.cancel()
        #expect(await !watcher.value)
        await request.value
        #expect(clock.now - start < .seconds(40), "ended by the timeout")
    }

    @Test func aCancelledRequestIsReleasedAlone() async {
        let (cancelled, other) = (Task { await gate.pass() }, Task { await gate.pass() })
        #expect(await gate.holds(2, within: .seconds(30)))
        cancelled.cancel()
        await cancelled.value
        #expect(await gate.holds(1, within: .zero))
        await gate.open()
        await other.value
    }
}
