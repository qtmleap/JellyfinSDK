import Foundation

/// The credit that the license of the bundled Jellyfin icon asks for. Show it where the app lists its licenses.
public enum JellyfinAttribution {
    /// Covers the icon in `JellyfinBrandLockup` and the shape `JellyfinMark`. In English, as license notices are.
    public static let iconCredit =
        "Jellyfin icon © Jellyfin contributors, licensed under CC BY-SA 4.0 (\(licenseURL.absoluteString)). "
            + "Source: \(sourceURL.absoluteString)"
    public static let licenseName = "CC BY-SA 4.0"
    public static let licenseURL = link("https://creativecommons.org/licenses/by-sa/4.0/")
    public static let sourceURL = link("https://github.com/jellyfin/jellyfin-ux")

    private static func link(_ string: StaticString) -> URL {
        guard let url = URL(string: "\(string)") else { preconditionFailure("Not a URL: \(string)") }
        return url
    }
}
