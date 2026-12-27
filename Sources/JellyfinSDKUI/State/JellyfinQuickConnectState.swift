/// What the Quick Connect sheet shows.
public struct JellyfinQuickConnectState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case requesting
        case waiting
        /// Approved; waiting for the host app to finish signing in.
        case finalizing
        case expired
        case failed(message: String)
    }

    public var phase: Phase
    public var code: String?

    public init(phase: Phase, code: String? = nil) {
        self.phase = phase
        self.code = code
    }

    public var canRetry: Bool {
        switch phase {
            case .expired, .failed:
                true
            case .requesting, .waiting, .finalizing:
                false
        }
    }

    /// What VoiceOver says on reaching this state.
    var announcement: String {
        switch phase {
            case .requesting:
                JellyfinStrings.string("quickConnect.requesting")
            case .waiting:
                JellyfinStrings.string("quickConnect.announcement \(Self.spoken(code ?? ""))")
            case .finalizing:
                JellyfinStrings.string("login.signingIn")
            case .expired:
                JellyfinStrings.string("quickConnect.expired")
            case let .failed(message):
                message
        }
    }

    /// Six digit codes are shown as `123 456` so they are easier to retype elsewhere.
    public static func grouped(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }

    /// Spaced out so VoiceOver reads digits rather than one large number.
    public static func spoken(_ code: String) -> String {
        code.map(String.init).joined(separator: " ")
    }
}
