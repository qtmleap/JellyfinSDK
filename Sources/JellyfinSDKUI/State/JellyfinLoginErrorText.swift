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

    /// None of the switches below has a `default`, so a new `JellyfinAPIError` case fails to compile until it is
    /// localized.
    private static func message(for error: JellyfinAPIError, context: Context) -> String {
        accessMessage(for: error, context: context)
            ?? serverMessage(for: error)
            ?? connectionMessage(for: error)
    }

    /// The server refused who is asking or how.
    private static func accessMessage(for error: JellyfinAPIError, context: Context) -> String? {
        switch error {
            case .unauthorized:
                if context == .password {
                    JellyfinStrings.string("error.credentials")
                } else {
                    JellyfinStrings.string("error.unauthorized")
                }
            case .forbidden:
                JellyfinStrings.string("error.forbidden")
            case .rateLimited:
                JellyfinStrings.string("error.rateLimited")
            case .quickConnectDisabled:
                JellyfinStrings.string("error.quickConnectDisabled")
            case .quickConnectExpired:
                JellyfinStrings.string("quickConnect.expired")
            case .invalidServerURL, .notFound, .serviceUnavailable, .endpointObsolete, .httpError, .networkUnavailable,
                 .timeout, .sslError, .untrustedCertificate, .insecureConnectionBlocked, .localNetworkDenied,
                 .transportError, .decodingError, .cancelled:
                nil
        }
    }

    /// Other failures where the server answered.
    private static func serverMessage(for error: JellyfinAPIError) -> String? {
        switch error {
            case .notFound:
                JellyfinStrings.string("error.notFound")
            case .serviceUnavailable:
                JellyfinStrings.string("error.serviceUnavailable")
            case .endpointObsolete:
                JellyfinStrings.string("error.endpointObsolete")
            case let .httpError(statusCode):
                JellyfinStrings.string("error.http \(String(statusCode))")
            case .invalidServerURL, .unauthorized, .forbidden, .rateLimited, .quickConnectDisabled,
                 .quickConnectExpired, .networkUnavailable, .timeout, .sslError, .untrustedCertificate,
                 .insecureConnectionBlocked, .localNetworkDenied, .transportError, .decodingError, .cancelled:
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
            case .untrustedCertificate:
                JellyfinStrings.string("error.untrustedCertificate")
            case .insecureConnectionBlocked:
                JellyfinStrings.string("error.insecureConnectionBlocked")
            case .localNetworkDenied:
                JellyfinStrings.string("error.localNetworkDenied")
            case .transportError:
                JellyfinStrings.string("error.transport")
            case .decodingError:
                JellyfinStrings.string("error.decoding")
            case .cancelled, .unauthorized, .forbidden, .notFound, .rateLimited, .serviceUnavailable,
                 .endpointObsolete, .httpError, .quickConnectDisabled, .quickConnectExpired:
                JellyfinStrings.string("error.unknown")
        }
    }
}
