import JellyfinSDK
import SwiftUI

/// Half-height sheet showing the Quick Connect code. Expiry and errors are retried in place.
public struct JellyfinQuickConnectSheet: View {
    private let model: JellyfinLoginModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Present it while `model.isQuickConnectPresented` is `true`.
    public init(model: JellyfinLoginModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                content
                    .padding(20)
                    .frame(maxWidth: .infinity, minHeight: 130)
                    .jellyfinCard()
                if model.quickConnect?.canRetry == true, model.isQuickConnectAvailable {
                    retryButton
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: JellyfinAuthMetrics.maxWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 16)
        }
        .background(theme.resolvedSheetBackground.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let message = model.toastMessage {
                JellyfinToast(message: message)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toastMessage)
        .jellyfinThemed(theme)
        .tint(model.configuration.accentColor)
        .authSheetSizing()
        .presentationDetents(Self.detents(for: dynamicTypeSize))
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(model.isFinalizing)
        .onChange(of: model.quickConnect, initial: true) { _, state in
            guard let state else { return }
            AuthPlatform.announce(state.announcement)
        }
    }

    private var theme: JellyfinLoginTheme { model.configuration.theme }

    /// Half the screen is too little for the code and its explanation at accessibility sizes.
    static func detents(for size: DynamicTypeSize) -> Set<PresentationDetent> {
        size.isAccessibilitySize ? [.large] : [.medium, .large]
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "Quick Connect")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                if let server = model.discoveredServer {
                    Text(verbatim: "\(server.info.serverName) · \(server.serverURL.absoluteString)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .truncationMode(.middle)
                        .accessibilityIdentifier("jellyfin.quickconnect.server")
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            closeButton
        }
    }

    private var closeButton: some View {
        Button {
            model.dismissQuickConnect()
        } label: {
            Image(systemName: "xmark")
                .font(.footnote.weight(.bold))
                // Larger, it would outgrow its circle.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(AuthPlatform.subtleFill, in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.borderless)
        .authCancelShortcut()
        .disabled(model.isFinalizing)
        .accessibilityLabel(JellyfinStrings.string("common.close"))
        .accessibilityIdentifier("jellyfin.quickconnect.close")
    }

    @ViewBuilder private var content: some View {
        switch model.quickConnect?.phase {
            case .requesting:
                progress(JellyfinStrings.string("quickConnect.requesting"))
            case .waiting:
                VStack(spacing: 12) {
                    if let code = model.quickConnect?.code {
                        codeView(code)
                        Text(JellyfinStrings.string("quickConnect.hint"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    progress(JellyfinStrings.string("quickConnect.waiting"))
                }
            case .finalizing:
                progress(JellyfinStrings.string("login.signingIn"))
            case .expired:
                status(
                    JellyfinStrings.string("quickConnect.expired"),
                    systemImage: "clock.badge.exclamationmark",
                )
            case let .failed(message):
                status(message, systemImage: "exclamationmark.circle")
            case nil:
                EmptyView()
        }
    }

    @ViewBuilder
    private func codeView(_ code: String) -> some View {
        if AuthPlatform.supportsClipboard {
            Button {
                model.copyCode()
                AuthPlatform.announce(JellyfinStrings.string("quickConnect.copied"))
            } label: {
                VStack(spacing: 8) {
                    codeText(code)
                    Label(JellyfinStrings.string("quickConnect.copy"), systemImage: "doc.on.doc")
                        .font(.footnote)
                        .foregroundStyle(.tint)
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(JellyfinStrings.string("quickConnect.code"))
            .accessibilityValue(JellyfinQuickConnectState.spoken(code))
            .accessibilityHint(JellyfinStrings.string("quickConnect.copy"))
            .accessibilityIdentifier("jellyfin.quickconnect.code")
        } else {
            codeText(code)
                .accessibilityLabel(JellyfinStrings.string("quickConnect.code"))
                .accessibilityValue(JellyfinQuickConnectState.spoken(code))
                .accessibilityIdentifier("jellyfin.quickconnect.code")
        }
    }

    private func codeText(_ code: String) -> some View {
        Text(verbatim: JellyfinQuickConnectState.grouped(code))
            .font(.system(.largeTitle, design: .monospaced, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("jellyfin.quickconnect.status")
    }

    private func status(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("jellyfin.quickconnect.status")
    }

    private var retryButton: some View {
        Button(JellyfinStrings.string("quickConnect.newCode")) {
            model.retryQuickConnect()
        }
        .buttonStyle(
            JellyfinPrimaryButtonStyle(
                fill: model.configuration.accentColor,
                label: model.configuration.onAccentColor,
            ),
        )
        .accessibilityIdentifier("jellyfin.quickconnect.retry")
    }
}
