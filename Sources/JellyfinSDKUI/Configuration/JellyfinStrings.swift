import Foundation

/// Looks strings up in this package's catalog instead of the host app's main bundle.
enum JellyfinStrings {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: .module)
    }
}
