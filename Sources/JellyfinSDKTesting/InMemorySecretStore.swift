import Foundation
import JellyfinSDK
import os

/// Keeps secrets in memory and fails on demand, like a Keychain that is locked or refuses a change.
public final class InMemorySecretStore: JellyfinSecretStore {
    public struct Fault: Error, Equatable {
        public init() {}
    }

    public struct Faults: Sendable {
        /// Keys whose operations fail, as long as they are in the set.
        public var reads: Set<String> = []
        public var writes: Set<String> = []
        public var removals: Set<String> = []
        /// Keys whose removal reports success but leaves the value.
        public var silentRemovals: Set<String> = []
        /// How many of the next writes to a key fail.
        public var nextWrites: [String: Int] = [:]
        /// Every operation fails.
        public var isLocked = false

        public init() {}
    }

    private struct State {
        var values: [String: String]
        var faults = Faults()
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(_ values: [String: String] = [:]) {
        state = OSAllocatedUnfairLock(initialState: State(values: values))
    }

    /// The stored values, unaffected by faults. Assign to seed or change them behind the back of the code under test.
    public var values: [String: String] {
        get { state.withLock { $0.values } }
        set { state.withLock { $0.values = newValue } }
    }

    public var faults: Faults {
        get { state.withLock { $0.faults } }
        set { state.withLock { $0.faults = newValue } }
    }

    public func string(forKey key: String) throws -> String? {
        try state.withLock {
            guard !$0.faults.isLocked, !$0.faults.reads.contains(key) else { throw Fault() }
            return $0.values[key]
        }
    }

    public func set(_ value: String, forKey key: String) throws {
        try state.withLock {
            guard !$0.faults.isLocked, !$0.faults.writes.contains(key) else { throw Fault() }
            if let remaining = $0.faults.nextWrites[key], remaining > 0 {
                $0.faults.nextWrites[key] = remaining - 1
                throw Fault()
            }
            $0.values[key] = value
        }
    }

    public func remove(_ key: String) throws {
        try state.withLock {
            guard !$0.faults.isLocked, !$0.faults.removals.contains(key) else { throw Fault() }
            guard !$0.faults.silentRemovals.contains(key) else { return }
            $0.values[key] = nil
        }
    }
}
