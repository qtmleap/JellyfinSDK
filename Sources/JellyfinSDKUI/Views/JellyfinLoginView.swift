import JellyfinSDK
import SwiftUI

/// The sign-in flow: server address, then username and password or Quick Connect.
///
/// The configuration is read once, when the view first appears.
public struct JellyfinLoginView<AppIcon: View>: View {
    enum Field {
        case server
        case username
        case password
    }

    @State var model: JellyfinLoginModel
    @State var isPasswordVisible = false
    @FocusState var focusedField: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let appIcon: AppIcon

    public init(
        configuration: JellyfinLoginConfiguration,
        provider: any JellyfinAuthProvider,
        @ViewBuilder appIcon: () -> AppIcon,
    ) {
        _model = State(initialValue: JellyfinLoginModel(configuration: configuration, provider: provider))
        self.appIcon = appIcon()
    }

    public var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 20) {
                        header
                        switch model.step {
                            case .server:
                                serverStep
                            case .signIn:
                                signInStep
                        }
                    }
                    .frame(maxWidth: JellyfinAuthMetrics.maxWidth)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    // Centered when there is room, scrollable when the keyboard takes it away.
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(AuthPlatform.groupedBackground.ignoresSafeArea())
            .authInlineNavigationTitle()
            .toolbar { dismissToolbar }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.step)
        }
        .tint(model.configuration.accentColor)
        .sheet(isPresented: $model.isQuickConnectPresented) {
            JellyfinQuickConnectSheet(model: model)
        }
        .interactiveDismissDisabled(model.isFinalizing)
        .onChange(of: model.step) { _, step in
            isPasswordVisible = false
            focusedField = step == .server ? .server : .username
        }
        .onDisappear {
            model.cancel()
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            JellyfinBrandLockup { appIcon }
                .padding(.bottom, 8)
            Text(model.configuration.appName)
                .font(.title.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text(model.configuration.subtitle ?? JellyfinStrings.string("login.subtitle.default"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
    }

    @ToolbarContentBuilder private var dismissToolbar: some ToolbarContent {
        if let dismiss {
            ToolbarItem(placement: .cancellationAction) {
                Button(dismiss.title) {
                    model.cancel()
                    dismiss.action()
                }
                .disabled(model.isFinalizing)
                .accessibilityIdentifier("jellyfin.login.dismiss")
            }
        }
    }

    private var dismiss: (title: String, action: @MainActor @Sendable () -> Void)? {
        switch model.configuration.dismissButton {
            case .none:
                nil
            case let .later(action):
                (JellyfinStrings.string("common.later"), action)
            case let .cancel(action):
                (JellyfinStrings.string("common.cancel"), action)
        }
    }
}
