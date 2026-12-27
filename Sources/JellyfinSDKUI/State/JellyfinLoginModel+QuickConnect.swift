import Foundation
import JellyfinSDK

extension JellyfinLoginModel {
    /// Consecutive transient poll failures tolerated before giving up on a code.
    static var maxTransientFailures: Int { 3 }

    /// Sheet presentation; setting `false` cancels polling.
    public var isQuickConnectPresented: Bool {
        get { quickConnect != nil }
        set {
            if !newValue {
                dismissQuickConnect()
            }
        }
    }

    /// A code is being requested, polled or redeemed.
    var isQuickConnectActive: Bool {
        switch quickConnect?.phase {
            case .requesting, .waiting, .finalizing:
                true
            case .expired, .failed, nil:
                false
        }
    }

    @discardableResult
    public func startQuickConnect() -> Task<Void, Never>? {
        guard step == .signIn, quickConnect == nil, !isBusy, isQuickConnectAvailable else { return nil }
        errorMessage = nil
        return requestQuickConnectCode()
    }

    /// Fetches a fresh code after expiry or failure, keeping the sheet open.
    @discardableResult
    public func retryQuickConnect() -> Task<Void, Never>? {
        guard quickConnect?.canRetry == true, !isBusy, !isQuickConnectRejected else { return nil }
        return requestQuickConnectCode()
    }

    public func dismissQuickConnect() {
        guard !isFinalizing else { return }
        discardQuickConnect()
    }

    /// Closes the sheet and makes every pending answer stale. Not for use while `onAuthenticated` runs.
    func discardQuickConnect() {
        quickConnectGeneration += 1
        quickConnectTask?.cancel()
        quickConnectTask = nil
        quickConnect = nil
        clearToast()
    }

    @discardableResult
    public func copyCode() -> Task<Void, Never>? {
        guard let code = quickConnect?.code else { return nil }
        writeClipboard(code)
        toastTask?.cancel()
        toastMessage = JellyfinStrings.string("quickConnect.copied")
        let task = Task { [sleep, toastDuration] in
            try? await sleep(toastDuration)
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
        toastTask = task
        return task
    }

    private func clearToast() {
        toastTask?.cancel()
        toastTask = nil
        toastMessage = nil
    }

    private func requestQuickConnectCode() -> Task<Void, Never>? {
        guard let server = discoveredServer else { return nil }
        quickConnectGeneration += 1
        let generation = quickConnectGeneration
        quickConnectTask?.cancel()
        clearToast()
        quickConnect = JellyfinQuickConnectState(phase: .requesting)
        let task = Task {
            await withTaskCancellationHandler {
                await runQuickConnect(server: server, generation: generation)
            } onCancel: {
                // The request that is running may take its time to notice.
                Task { @MainActor in self.abandonQuickConnect(generation) }
            }
            // The hop above may still be on its way, but whoever awaits this task finds everything settled.
            if Task.isCancelled { abandonQuickConnect(generation) }
        }
        quickConnectTask = task
        return task
    }

    /// Closes the sheet of an attempt whose task was cancelled from outside. Not while the host finishes signing in, and
    /// not when there is an outcome to show.
    private func abandonQuickConnect(_ generation: Int) {
        guard generation == quickConnectGeneration, !isFinalizing, isQuickConnectActive else { return }
        discardQuickConnect()
    }

    /// A newer request, a dismissal or a cancelled task makes every result of this one stale.
    private func isCurrent(_ generation: Int) -> Bool {
        generation == quickConnectGeneration && !Task.isCancelled
    }

    private func runQuickConnect(server: DiscoveredServer, generation: Int) async {
        do {
            let session = try await provider.initiateQuickConnect(serverURL: server.serverURL)
            guard isCurrent(generation) else { return }
            quickConnect = JellyfinQuickConnectState(phase: .waiting, code: session.code)
            guard let authenticated = try await poll(session, server: server, generation: generation),
                  isCurrent(generation)
            else { return }
            quickConnect?.phase = .finalizing
            try await finalize(authenticated)
            guard generation == quickConnectGeneration else { return }
            password = ""
            quickConnect = nil
            clearToast()
        } catch {
            // A host that fails still has something to tell after a cancellation; a request does not.
            guard isCurrent(generation) || (generation == quickConnectGeneration && quickConnect?.phase == .finalizing)
            else { return }
            handleQuickConnect(error)
        }
    }

    /// Returns `nil` when the code expired or this attempt went stale.
    private func poll(
        _ session: QuickConnectSession,
        server: DiscoveredServer,
        generation: Int,
    ) async throws -> AuthenticatedSession? {
        var failures = 0
        for _ in 0 ..< maxPolls {
            try await sleep(pollInterval)
            guard isCurrent(generation) else { return nil }
            do {
                let status = try await provider.pollQuickConnect(session, serverInfo: server.info)
                guard isCurrent(generation) else { return nil }
                failures = 0
                switch status {
                    case .pending:
                        continue
                    case .expired:
                        quickConnect?.phase = .expired
                        return nil
                    case let .authenticated(authenticated):
                        return authenticated
                }
            } catch where JellyfinLoginErrorText.isTransient(error) && failures < Self.maxTransientFailures {
                failures += 1
            } catch JellyfinAPIError.notFound {
                // The server forgets a code once it expires.
                guard isCurrent(generation) else { return nil }
                quickConnect?.phase = .expired
                return nil
            }
        }
        guard isCurrent(generation) else { return nil }
        quickConnect?.phase = .expired
        return nil
    }

    private func handleQuickConnect(_ error: any Error) {
        if JellyfinLoginErrorText.isCancellation(error) {
            quickConnect = nil
            return
        }
        let context: JellyfinLoginErrorText.Context =
            quickConnect?.phase == .finalizing ? .completion : .quickConnect
        if let apiError = error as? JellyfinAPIError {
            if case .quickConnectExpired = apiError {
                quickConnect?.phase = .expired
                return
            }
            if case .quickConnectDisabled = apiError {
                isQuickConnectRejected = true
            }
        }
        let message = JellyfinLoginErrorText.message(for: error, context: context)
        quickConnect?.phase = .failed(message: message)
    }
}
