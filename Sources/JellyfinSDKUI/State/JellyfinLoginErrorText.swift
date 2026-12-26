import Foundation
import JellyfinSDK

/// Turns errors into the short messages shown under the form.
enum JellyfinLoginErrorText {
    enum Context {
        case discovery
        case password
        case quickConnect
        case completion
    }

    static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let apiError = error as? JellyfinAPIError, case .cancelled = apiError {
            return true
        }
        return false
    }

    /// Errors worth polling through instead of abandoning the Quick Connect code.
    static func isTransient(_ error: any Error) -> Bool {
        (error as? JellyfinAPIError)?.isTransient ?? false
    }

    static func message(for error: any Error, context: Context) -> String {
        if let apiError = error as? JellyfinAPIError {
            return message(for: apiError, context: context)
        }
        if let storageError = error as? JellyfinStorageError {
            return message(for: storageError)
        }
        if context == .completion, let description = (error as? any LocalizedError)?.errorDescription {
            return description
        }
        return JellyfinStrings.string("error.unknown")
    }

    /// The SDK's own descriptions are English only.
    private static func message(for error: JellyfinStorageError) -> String {
        switch error {
            case .credentialsNotSaved:
                JellyfinStrings.string("error.storage.notSaved")
            case .credentialsNotErased:
                JellyfinStrings.string("error.storage.notErased")
            case .accountNotFound, .ambiguousUserId:
                JellyfinStrings.string("error.storage.accountNotFound")
        }
    }

    private static func message(for error: JellyfinAPIError, context: Context) -> String {
        if case .unauthorized = error, context == .password {
            return JellyfinStrings.string("error.credentials")
        }
        if case let .httpError(statusCode) = error {
            return JellyfinStrings.string("error.http \(String(statusCode))")
        }
        return rejectionMessage(for: error) ?? connectionMessage(for: error)
    }

    /// Failures where the server answered.
    private static func rejectionMessage(for error: JellyfinAPIError) -> String? {
        switch error {
            case .unauthorized:
                JellyfinStrings.string("error.unauthorized")
            case .forbidden:
                JellyfinStrings.string("error.forbidden")
            case .notFound:
                JellyfinStrings.string("error.notFound")
            case .rateLimited:
                JellyfinStrings.string("error.rateLimited")
            case .quickConnectDisabled:
                JellyfinStrings.string("error.quickConnectDisabled")
            case .quickConnectExpired:
                JellyfinStrings.string("quickConnect.expired")
            default:
                nil
        }
    }

    /// Failures to reach the server or to understand it.
    private static func connectionMessage(for error: JellyfinAPIError) -> String {
        switch error {
            case .invalidServerURL:
                JellyfinStrings.string("login.server.invalid")
            case .networkUnavailable:
                JellyfinStrings.string("error.network")
            case .timeout:
                JellyfinStrings.string("error.timeout")
            case .sslError:
                JellyfinStrings.string("error.ssl")
            case .transportError:
                JellyfinStrings.string("error.transport")
            case .decodingError:
                JellyfinStrings.string("error.decoding")
            default:
                JellyfinStrings.string("error.unknown")
        }
    }
}
