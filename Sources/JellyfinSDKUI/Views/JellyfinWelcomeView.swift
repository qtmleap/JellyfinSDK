import SwiftUI

/// The artwork of a welcome slide.
public enum JellyfinWelcomeVisual: Hashable, Sendable {
    /// The icon the app passes to `JellyfinWelcomeView`.
    case appIcon
    /// An SF Symbol on a tinted circle.
    case systemImage(String)
}

/// One page of the welcome carousel. The app supplies text that is already localized.
public struct JellyfinWelcomeSlide: Identifiable, Hashable, Sendable {
    public let id: String
    public let visual: JellyfinWelcomeVisual
    public let title: String
    public let subtitle: String

    public init(id: String, visual: JellyfinWelcomeVisual, title: String, subtitle: String) {
        self.id = id
        self.visual = visual
        self.title = title
        self.subtitle = subtitle
    }
}

/// The quieter way in below the primary button, typically a demo server.
public struct JellyfinWelcomeSecondaryAction {
    public let title: String
    public let busyTitle: String
    public let isBusy: Bool
    public let accessibilityIdentifier: String
    public let action: @MainActor () -> Void

    public init(
        title: String,
        busyTitle: String,
        isBusy: Bool = false,
        accessibilityIdentifier: String = "login.try-demo",
        action: @escaping @MainActor () -> Void,
    ) {
        self.title = title
        self.busyTitle = busyTitle
        self.isBusy = isBusy
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    /// "Try Demo Server", with this package's translations.
    public static func tryDemo(isBusy: Bool = false, action: @escaping @MainActor () -> Void) -> Self {
        Self(
            title: JellyfinStrings.string("welcome.try-demo"),
            busyTitle: JellyfinStrings.string("welcome.demo-connecting"),
            isBusy: isBusy,
            action: action,
        )
    }

    var currentTitle: String { isBusy ? busyTitle : title }
}

private enum WelcomeMetrics {
    static let maxWidth: CGFloat = 520
    static let iconSize: CGFloat = 112
    static let iconRadius: CGFloat = 26
    static let badgeSize: CGFloat = 128
    static let symbolSize: CGFloat = 52
}

/// The first-launch screen: a paged introduction with the ways in pinned below it,
/// so nobody has to swipe to get started.
public struct JellyfinWelcomeView<AppIcon: View>: View {
    let slides: [JellyfinWelcomeSlide]
    let accentColor: Color
    let onAccentColor: Color
    let primaryButtonTitle: String?
    let secondaryAction: JellyfinWelcomeSecondaryAction?
    let onConnect: @MainActor () -> Void
    private let appIcon: AppIcon

    @State private var selection: String
    @FocusState private var isPrimaryFocused: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    public init(
        slides: [JellyfinWelcomeSlide],
        accentColor: Color = .accentColor,
        onAccentColor: Color = .white,
        primaryButtonTitle: String? = nil,
        secondaryAction: JellyfinWelcomeSecondaryAction? = nil,
        onConnect: @escaping @MainActor () -> Void,
        @ViewBuilder appIcon: () -> AppIcon,
    ) {
        self.slides = slides
        self.accentColor = accentColor
        self.onAccentColor = onAccentColor
        self.primaryButtonTitle = primaryButtonTitle
        self.secondaryAction = secondaryAction
        self.onConnect = onConnect
        self.appIcon = appIcon()
        _selection = State(initialValue: slides.first?.id ?? "")
    }

    var resolvedPrimaryTitle: String { primaryButtonTitle ?? JellyfinStrings.string("welcome.connect") }
    /// Connecting while the demo is signing in would start a second flow.
    var isPrimaryDisabled: Bool { secondaryAction?.isBusy == true }
    private var isCompactHeight: Bool { verticalSizeClass == .compact }

    public var body: some View {
        VStack(spacing: 0) {
            pager
            actions
        }
        .background(AuthPlatform.groupedBackground.ignoresSafeArea())
        .tint(accentColor)
        .defaultFocus($isPrimaryFocused, true)
        // Contain the children, or the screen's identifier would replace the buttons' own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.welcome")
    }

    // MARK: - Carousel

    private var pager: some View {
        #if os(macOS)
        // macOS has no paged style; its default `TabView` would draw an empty tab bar.
        VStack(spacing: 0) {
            if let slide = slides.first(where: { $0.id == selection }) ?? slides.first {
                page(slide)
            }
            pageDots
        }
        #else
        TabView(selection: $selection) {
            ForEach(slides) { slide in
                page(slide)
                    #if os(tvOS)
                    // The remote only turns pages while the page itself has focus.
                    .focusable()
                    #endif
                    .tag(slide.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        #if os(iOS)
        // Without a backdrop the dots vanish into a light background.
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        #endif
        #endif
    }

    #if os(macOS)
    private var pageDots: some View {
        HStack(spacing: 0) {
            ForEach(slides) { slide in
                Button {
                    selection = slide.id
                } label: {
                    Circle()
                        .fill(slide.id == selection ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary))
                        .frame(width: 8, height: 8)
                        .frame(width: 20, height: 20)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(slide.title)
                .accessibilityAddTraits(slide.id == selection ? .isSelected : [])
            }
        }
    }
    #endif

    private func page(_ slide: JellyfinWelcomeSlide) -> some View {
        GeometryReader { geometry in
            let layout = isCompactHeight
                ? AnyLayout(HStackLayout(spacing: 24))
                : AnyLayout(VStackLayout(spacing: 28))
            // Scrolls instead of clipping at large text sizes.
            ScrollView {
                layout {
                    artwork(slide.visual)
                    caption(slide)
                }
                .frame(maxWidth: WelcomeMetrics.maxWidth)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                // Room for the page dots.
                .padding(.bottom, 56)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    /// Decorative: the caption says it all.
    private func artwork(_ visual: JellyfinWelcomeVisual) -> some View {
        Group {
            switch visual {
                case .appIcon:
                    appIcon
                        .frame(width: WelcomeMetrics.iconSize, height: WelcomeMetrics.iconSize)
                        .clipShape(.rect(cornerRadius: WelcomeMetrics.iconRadius, style: .continuous))
                case let .systemImage(name):
                    Image(systemName: name)
                        .font(.system(size: WelcomeMetrics.symbolSize))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(accentColor)
                        .frame(width: WelcomeMetrics.badgeSize, height: WelcomeMetrics.badgeSize)
                        .background(accentColor.opacity(0.12), in: .circle)
            }
        }
        .accessibilityHidden(true)
    }

    private func caption(_ slide: JellyfinWelcomeSlide) -> some View {
        VStack(spacing: 8) {
            Text(slide.title)
                .font(.title.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text(slide.subtitle)
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Pinned actions

    /// Side by side where height is scarce, as on an iPhone in landscape.
    private var actions: some View {
        let layout = isCompactHeight
            ? AnyLayout(HStackLayout(spacing: 12))
            : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            Button(action: onConnect) {
                Text(resolvedPrimaryTitle)
            }
            .buttonStyle(JellyfinPrimaryButtonStyle(fill: accentColor, label: onAccentColor))
            .disabled(isPrimaryDisabled)
            .focused($isPrimaryFocused)
            .accessibilityIdentifier("onboarding.welcome.connect")
            if let secondaryAction {
                secondaryButton(secondaryAction)
            }
        }
        .frame(maxWidth: WelcomeMetrics.maxWidth)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }

    private func secondaryButton(_ secondary: JellyfinWelcomeSecondaryAction) -> some View {
        Button(action: secondary.action) {
            HStack(spacing: 8) {
                if secondary.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(secondary.currentTitle)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .disabled(secondary.isBusy)
        .accessibilityIdentifier(secondary.accessibilityIdentifier)
    }
}
