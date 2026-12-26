/// Holds callers until `open()`, and lets a test wait for one to arrive. Ignores task cancellation
/// on purpose, so tests prove that stale results are discarded rather than merely never produced.
actor Gate {
    private var blocked: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func pass() async {
        guard !isOpen else { return }
        for arrival in arrivals {
            arrival.resume()
        }
        arrivals = []
        await withCheckedContinuation { blocked.append($0) }
    }

    func waitForArrival() async {
        guard blocked.isEmpty else { return }
        await withCheckedContinuation { arrivals.append($0) }
    }

    func open() {
        isOpen = true
        for continuation in blocked {
            continuation.resume()
        }
        blocked = []
    }
}
