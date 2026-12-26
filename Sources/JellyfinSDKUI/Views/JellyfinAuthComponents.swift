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
            JellyfinMark()
                .fill(Self.brandGradient, style: FillStyle(eoFill: true))
                .frame(width: 30, height: 30)
                .frame(width: JellyfinAuthMetrics.tileSize, height: JellyfinAuthMetrics.tileSize)
                .background(
                    AuthPlatform.surface,
                    in: .rect(cornerRadius: JellyfinAuthMetrics.tileRadius, style: .continuous),
                )
        }
        .accessibilityHidden(true)
    }

    private static var brandGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 170 / 255, green: 92 / 255, blue: 195 / 255),
                Color(red: 0, green: 164 / 255, blue: 220 / 255),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing,
        )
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

        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: JellyfinAuthMetrics.rowHeight)
                .foregroundStyle(isEnabled ? label : AuthPlatform.disabledLabel)
                .background(isEnabled ? fill : AuthPlatform.disabledFill, in: .capsule)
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
                .foregroundStyle(.secondary)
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

/// A short line under a card: validation, destination or error.
struct JellyfinFooter: View {
    let text: String
    var systemImage: String?
    var isError = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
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
    /// One level of grouped surface; never nest these.
    func jellyfinCard() -> some View {
        background(
            AuthPlatform.surface,
            in: .rect(cornerRadius: JellyfinAuthMetrics.cardRadius, style: .continuous),
        )
    }
}
