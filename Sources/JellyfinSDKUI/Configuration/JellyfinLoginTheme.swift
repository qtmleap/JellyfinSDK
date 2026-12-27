import SwiftUI

/// The colors behind and around the content of the sign-in screens. Whatever is `nil` keeps the look of the system.
///
/// Give every color a light and a dark variant if the app has both. The accent color belongs to
/// `JellyfinLoginConfiguration`.
public struct JellyfinLoginTheme: Sendable, Equatable {
    /// Behind the whole screen. `.clear` shows what the app draws behind the view, such as a gradient.
    public var screenBackground: Color?
    /// Behind the Quick Connect sheet, which cannot show the app's own background. Defaults to `screenBackground`, unless
    /// that is `.clear`.
    public var sheetBackground: Color?
    /// Fill of the input fields and cards.
    public var surface: Color?
    /// Outline of the input fields. The system look has one on macOS only, where fields are as white as the window.
    public var fieldBorder: Color?
    /// Used on the background and on `surface`, so it has to be readable on both. The same goes for `secondaryText`.
    public var primaryText: Color?
    public var secondaryText: Color?

    public static let system = JellyfinLoginTheme()

    public init(
        screenBackground: Color? = nil,
        sheetBackground: Color? = nil,
        surface: Color? = nil,
        fieldBorder: Color? = nil,
        primaryText: Color? = nil,
        secondaryText: Color? = nil,
    ) {
        self.screenBackground = screenBackground
        self.sheetBackground = sheetBackground
        self.surface = surface
        self.fieldBorder = fieldBorder
        self.primaryText = primaryText
        self.secondaryText = secondaryText
    }

    // MARK: - Resolved colors

    var resolvedScreenBackground: Color { screenBackground ?? AuthPlatform.groupedBackground }
    var resolvedSurface: Color { surface ?? AuthPlatform.surface }
    var resolvedFieldBorder: Color { fieldBorder ?? AuthPlatform.fieldBorder }

    var resolvedSecondaryText: AnyShapeStyle { secondaryText.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary) }

    var resolvedDisabledFill: Color { primaryText?.opacity(0.1) ?? AuthPlatform.disabledFill }
    var resolvedDisabledLabel: Color { primaryText?.opacity(0.4) ?? AuthPlatform.disabledLabel }

    var resolvedSheetBackground: Color {
        if let sheetBackground { return sheetBackground }
        return screenBackground == .clear ? AuthPlatform.groupedBackground : resolvedScreenBackground
    }
}

extension EnvironmentValues {
    @Entry var jellyfinLoginTheme = JellyfinLoginTheme.system
}

extension View {
    /// Hands `theme` to the parts of a screen and colors its text.
    func jellyfinThemed(_ theme: JellyfinLoginTheme) -> some View {
        modifier(JellyfinThemedText(theme: theme))
            .environment(\.jellyfinLoginTheme, theme)
    }

    /// Use this instead of `.foregroundStyle(.secondary)`, which on a `Text` draws the theme's primary color at half
    /// strength and ignores `secondaryText`.
    func jellyfinSecondaryText() -> some View {
        modifier(JellyfinSecondaryText())
    }
}

/// `.primary` further down follows the level set here. For `.secondary`, see `jellyfinSecondaryText()`.
private struct JellyfinThemedText: ViewModifier {
    let theme: JellyfinLoginTheme

    func body(content: Content) -> some View {
        if theme.primaryText == nil, theme.secondaryText == nil {
            content
        } else {
            content.foregroundStyle(theme.primaryText ?? .primary, theme.secondaryText ?? .secondary)
        }
    }
}

private struct JellyfinSecondaryText: ViewModifier {
    @Environment(\.jellyfinLoginTheme) private var theme

    func body(content: Content) -> some View {
        content.foregroundStyle(theme.resolvedSecondaryText)
    }
}
