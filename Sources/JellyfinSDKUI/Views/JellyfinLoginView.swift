import JellyfinSDK
import SwiftUI

/// The sign-in flow: server address, then username and password or Quick Connect.
///
/// The configuration is read once, when the view first appears.
public struct JellyfinLoginView<AppIcon: View>: View {
    @State var model: JellyfinLoginModel
    @State var isPasswordVisible = false
    @FocusState var focusedField: JellyfinLoginField?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
            .background(theme.resolvedScreenBackground.ignoresSafeArea())
            .authClearsNavigationBackground(theme.screenBackground != nil)
            .jellyfinThemed(theme)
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
        .onChange(of: model.lastFailure) { _, failure in
            guard let failure else { return }
            // The fields are still disabled during this update and would refuse the focus.
            Task {
                focusedField = failure.field
                AuthPlatform.announce(failure.message, isUrgent: true)
            }
        }
        .onDisappear {
            model.cancel()
        }
    }

    private var theme: JellyfinLoginTheme { model.configuration.theme }
    /// Large text needs the room more than the layout needs to stay put.
    var serverLineLimit: Int? { dynamicTypeSize.isAccessibilitySize ? nil : 1 }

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
                .authCancelShortcut(isEnabled: dismiss.isCancel)
                .disabled(model.isFinalizing)
                .accessibilityIdentifier("jellyfin.login.dismiss")
            }
        }
    }

    private struct Dismissal {
        let title: String
        /// Escape cancels, but putting the sign-in off is a decision and takes a deliberate tap.
        let isCancel: Bool
        let action: @MainActor @Sendable () -> Void
    }

    private var dismiss: Dismissal? {
        switch model.configuration.dismissButton {
            case .none:
                nil
            case let .later(action):
                Dismissal(title: JellyfinStrings.string("common.later"), isCancel: false, action: action)
            case let .cancel(action):
                Dismissal(title: JellyfinStrings.string("common.cancel"), isCancel: true, action: action)
        }
    }
}
