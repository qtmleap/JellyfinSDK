import JellyfinSDK
import SwiftUI

/// Everything an app customizes about the Jellyfin sign-in flow, apart from its icon.
public struct JellyfinLoginConfiguration: Sendable {
    /// The toolbar button that leaves the flow without signing in.
    public enum DismissAction: Sendable {
        case none
        case later(@MainActor @Sendable () -> Void)
        case cancel(@MainActor @Sendable () -> Void)
    }

    public enum Mode: Sendable {
        case standard(initialServerURL: URL? = nil)
        /// Signs in again against an already known server, for example after a 401.
        case reauthenticate(
            server: PublicServerInfo,
            serverURL: URL,
            username: String? = nil,
            expiredMessage: String? = nil,
            locksServer: Bool = true,
        )
    }

    public var appName: String
    public var subtitle: String?
    public var accentColor: Color
    public var onAccentColor: Color
    public var theme: JellyfinLoginTheme
    public var dismissButton: DismissAction
    public var mode: Mode
    /// The flow stays busy until this returns. Throwing shows the error and lets the user retry.
    public var onAuthenticated: @MainActor @Sendable (AuthenticatedSession) async throws -> Void

    /// Calm indigo, lighter in dark mode.
    public static var defaultAccentColor: Color { AuthPlatform.indigo }

    public init(
        appName: String,
        subtitle: String? = nil,
        accentColor: Color = JellyfinLoginConfiguration.defaultAccentColor,
        onAccentColor: Color = .white,
        theme: JellyfinLoginTheme = .system,
        dismissButton: DismissAction = .none,
        mode: Mode = .standard(),
        onAuthenticated: @escaping @MainActor @Sendable (AuthenticatedSession) async throws -> Void,
    ) {
        self.appName = appName
        self.subtitle = subtitle
        self.accentColor = accentColor
        self.onAccentColor = onAccentColor
        self.theme = theme
        self.dismissButton = dismissButton
        self.mode = mode
        self.onAuthenticated = onAuthenticated
    }
}
