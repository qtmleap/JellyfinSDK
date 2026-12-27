import SwiftUI

enum JellyfinAuthMetrics {
    static let cardRadius: CGFloat = 16
    static let rowHeight: CGFloat = 50
    static let tileSize: CGFloat = 48
    static let tileRadius: CGFloat = 12
    static let maxWidth: CGFloat = 480
    static let hairline: CGFloat = 0.5
}

/// "Your app ⇄ Jellyfin". Decorative, so hidden from VoiceOver.
public struct JellyfinBrandLockup<AppIcon: View>: View {
    private let appIcon: AppIcon
    @Environment(\.jellyfinLoginTheme) private var theme

    public init(@ViewBuilder appIcon: () -> AppIcon) {
        self.appIcon = appIcon()
    }

    public var body: some View {
        HStack(spacing: 10) {
            appIcon
                .frame(width: JellyfinAuthMetrics.tileSize, height: JellyfinAuthMetrics.tileSize)
                .clipShape(.rect(cornerRadius: JellyfinAuthMetrics.tileRadius, style: .continuous))
            Image(systemName: "arrow.left.arrow.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tertiary)
            Image("JellyfinIcon", bundle: .module)
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .frame(width: JellyfinAuthMetrics.tileSize, height: JellyfinAuthMetrics.tileSize)
                .background(
                    theme.resolvedSurface,
                    in: .rect(cornerRadius: JellyfinAuthMetrics.tileRadius, style: .continuous),
                )
        }
        .accessibilityHidden(true)
    }
}

/// The single primary action of a screen.
struct JellyfinPrimaryButtonStyle: ButtonStyle {
    let fill: Color
    let label: Color

    func makeBody(configuration: Configuration) -> some View {
        Capsule(configuration: configuration, fill: fill, label: label)
    }

    /// A nested view so the environment reflects the button's own enabled and focus state.
    private struct Capsule: View {
        let configuration: Configuration
        let fill: Color
        let label: Color
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.jellyfinLoginTheme) private var theme

        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: JellyfinAuthMetrics.rowHeight)
                .foregroundStyle(isEnabled ? label : theme.resolvedDisabledLabel)
                .background(isEnabled ? fill : theme.resolvedDisabledFill, in: .capsule)
                .contentShape(.capsule)
                .opacity(configuration.isPressed ? 0.7 : 1)
                .scaleEffect(isFocused ? 1.05 : 1)
        }
    }
}

/// A borderless icon button with a 44×44 hit target.
struct JellyfinIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .jellyfinSecondaryText()
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(accessibilityLabel)
    }
}

struct JellyfinHairline: View {
    var body: some View {
        Rectangle()
            .fill(AuthPlatform.separator)
            .frame(height: JellyfinAuthMetrics.hairline)
            .padding(.leading, 16)
            .accessibilityHidden(true)
    }
}

/// A short line under a card: validation, destination, warning or error.
struct JellyfinFooter: View {
    enum Tone {
        case neutral
        case warning
        case error
    }

    let text: String
    var systemImage: String?
    var tone = Tone.neutral
    @Environment(\.jellyfinLoginTheme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(tone == .warning ? AnyShapeStyle(.orange) : textStyle)
                    .accessibilityHidden(true)
            }
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(textStyle)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
    }

    /// Orange text would be too faint to read on a light background.
    private var textStyle: AnyShapeStyle {
        switch tone {
            case .neutral: theme.resolvedSecondaryText
            case .warning: AnyShapeStyle(.primary)
            case .error: AnyShapeStyle(.red)
        }
    }
}

/// Floats above content, so showing it never moves the layout.
struct JellyfinToast: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.footnote)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: .capsule)
            .padding(.bottom, 12)
            .allowsHitTesting(false)
            .accessibilityIdentifier("jellyfin.quickconnect.toast")
    }
}

extension View {
    /// The accent color, also where the theme colors the text around the link.
    func jellyfinLink(isDisabled: Bool) -> some View {
        modifier(JellyfinLink(isDisabled: isDisabled))
    }

    /// One level of grouped surface; never nest these.
    /// - Parameter isField: The card is where the user types, so its edge has to be visible.
    func jellyfinCard(isField: Bool = false) -> some View {
        modifier(JellyfinCard(isField: isField))
    }
}

private struct JellyfinLink: ViewModifier {
    let isDisabled: Bool
    @Environment(\.jellyfinLoginTheme) private var theme

    func body(content: Content) -> some View {
        content.foregroundStyle(isDisabled ? AnyShapeStyle(theme.resolvedDisabledLabel) : AnyShapeStyle(.tint))
    }
}

private struct JellyfinCard: ViewModifier {
    let isField: Bool
    @Environment(\.jellyfinLoginTheme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: JellyfinAuthMetrics.cardRadius, style: .continuous)
        content
            .background(theme.resolvedSurface, in: shape)
            .overlay {
                shape
                    .strokeBorder(isField ? theme.resolvedFieldBorder : AuthPlatform.cardBorder)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}
