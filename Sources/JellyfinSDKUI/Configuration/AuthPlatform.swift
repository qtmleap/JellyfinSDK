import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The only place that knows which platform the login UI is running on.
enum AuthPlatform {
    #if os(tvOS)
    static let supportsClipboard = false
    #else
    static let supportsClipboard = true
    #endif

    static var groupedBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #elseif os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color.clear
        #endif
    }

    static var surface: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #elseif os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color.primary.opacity(0.08)
        #endif
    }

    static var subtleFill: Color {
        #if os(iOS)
        Color(uiColor: .tertiarySystemFill)
        #else
        Color.primary.opacity(0.08)
        #endif
    }

    static var disabledFill: Color {
        #if os(iOS)
        Color(uiColor: .quaternarySystemFill)
        #else
        Color.primary.opacity(0.06)
        #endif
    }

    static var disabledLabel: Color {
        #if os(iOS)
        Color(uiColor: .tertiaryLabel)
        #else
        Color.primary.opacity(0.3)
        #endif
    }

    static var separator: Color {
        #if os(iOS)
        Color(uiColor: .separator)
        #elseif os(macOS)
        Color(nsColor: .separatorColor)
        #else
        Color.primary.opacity(0.2)
        #endif
    }

    /// Fields and windows have the same color on macOS, so without an outline nothing shows where to type. At least 3:1
    /// against that color, as WCAG 1.4.11 asks: #8A8A8E in light mode, #7C7C80 in dark mode.
    static var fieldBorder: Color {
        #if os(macOS)
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 124 / 255, green: 124 / 255, blue: 128 / 255, alpha: 1)
                    : NSColor(srgbRed: 138 / 255, green: 138 / 255, blue: 142 / 255, alpha: 1)
            },
        )
        #else
        Color.clear
        #endif
    }

    /// Cards that take no input only need a hint of an edge.
    static var cardBorder: Color {
        #if os(macOS)
        separator
        #else
        Color.clear
        #endif
    }

    /// #3B4CB8 in light mode, #5566E6 in dark mode (WCAG AA >= 4.5:1 with white foreground).
    static var indigo: Color {
        #if canImport(UIKit)
        Color(
            uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 85 / 255, green: 102 / 255, blue: 230 / 255, alpha: 1)
                    : UIColor(red: 59 / 255, green: 76 / 255, blue: 184 / 255, alpha: 1)
            },
        )
        #else
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 85 / 255, green: 102 / 255, blue: 230 / 255, alpha: 1)
                    : NSColor(srgbRed: 59 / 255, green: 76 / 255, blue: 184 / 255, alpha: 1)
            },
        )
        #endif
    }

    /// tvOS has no pasteboard.
    @MainActor
    static func copy(_ string: String) {
        #if os(iOS)
        UIPasteboard.general.string = string
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #endif
    }
}

extension View {
    func authURLInput() -> some View {
        #if os(macOS)
        autocorrectionDisabled()
        #else
        textContentType(.URL)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #endif
    }

    func authUsernameInput() -> some View {
        #if os(macOS)
        textContentType(.username)
            .autocorrectionDisabled()
        #else
        textContentType(.username)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #endif
    }

    func authPasswordInput() -> some View {
        #if os(macOS)
        textContentType(.password)
            .autocorrectionDisabled()
        #else
        textContentType(.password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #endif
    }

    func authInlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// Text fields draw their own chrome on macOS; the card already provides it.
    func authPlainTextField() -> some View {
        #if os(macOS)
        textFieldStyle(.plain)
        #else
        self
        #endif
    }

    func authSheetSizing() -> some View {
        #if os(macOS)
        frame(minWidth: 400, minHeight: 420)
        #else
        self
        #endif
    }
}
