import SwiftUI

// MARK: - Step 1: server address

extension JellyfinLoginView {
    var serverStep: some View {
        VStack(spacing: 8) {
            serverField
            serverFooter
            primaryButton(
                title: JellyfinStrings.string("login.continue"),
                busyTitle: JellyfinStrings.string("login.connecting"),
                isBusy: model.isConnecting,
            ) {
                model.connect()
            }
            .disabled(!model.canContinue)
            .accessibilityIdentifier("jellyfin.login.continue")
            .padding(.top, 8)
        }
    }

    private var serverField: some View {
        HStack(spacing: 4) {
            TextField(
                JellyfinStrings.string("login.server.placeholder"),
                text: $model.serverInput,
                // Verbatim, or the example address would be rendered as a link.
                prompt: Text(verbatim: "jellyfin.example.com"),
            )
            .authURLInput()
            .authPlainTextField()
            .submitLabel(.continue)
            .focused($focusedField, equals: .server)
            .onSubmit { model.connect() }
            .accessibilityLabel(JellyfinStrings.string("login.server.placeholder"))
            .accessibilityIdentifier("jellyfin.login.server-url")
            if !model.serverInput.isEmpty {
                JellyfinIconButton(
                    systemImage: "xmark.circle.fill",
                    accessibilityLabel: JellyfinStrings.string("login.server.clear"),
                ) {
                    model.serverInput = ""
                    focusedField = .server
                }
                .accessibilityIdentifier("jellyfin.login.server-url.clear")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: JellyfinAuthMetrics.rowHeight)
        .jellyfinCard(isField: true)
    }

    @ViewBuilder private var serverFooter: some View {
        if let message = model.errorMessage {
            errorFooter(message)
        } else {
            expiredFooter
            if let destination = model.destinationPreview {
                JellyfinFooter(text: JellyfinStrings.string("login.server.destination \(destination.absoluteString)"))
                    .accessibilityIdentifier("jellyfin.login.destination")
                if model.isDestinationUnencrypted {
                    unencryptedFooter
                }
            } else if model.hasInvalidServerInput {
                JellyfinFooter(text: JellyfinStrings.string("login.server.invalid"), tone: .error)
                    .accessibilityIdentifier("jellyfin.login.invalid-url")
            }
        }
    }
}

// MARK: - Step 2: credentials

extension JellyfinLoginView {
    var signInStep: some View {
        VStack(spacing: 8) {
            serverCard
            if model.isServerUnencrypted {
                unencryptedFooter
            }
            credentials
                .disabled(model.isBusy)
                .padding(.top, 8)
            if let message = model.errorMessage {
                errorFooter(message)
            } else {
                expiredFooter
            }
            primaryButton(
                title: JellyfinStrings.string("login.signIn"),
                busyTitle: JellyfinStrings.string("login.signingIn"),
                isBusy: model.isSigningIn,
            ) {
                model.signIn()
            }
            .disabled(!model.canSignIn)
            .accessibilityIdentifier("jellyfin.login.sign-in")
            .padding(.top, 8)
            if model.isQuickConnectAvailable {
                quickConnectButton
            }
        }
    }

    /// The green checkmark also reads as "secure", so a server without encryption gets a warning in its place.
    @ViewBuilder private var serverBadge: some View {
        if model.isServerUnencrypted {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityLabel(JellyfinStrings.string("login.server.unencrypted"))
                .accessibilityIdentifier("jellyfin.login.server-unencrypted")
        } else {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityLabel(JellyfinStrings.string("login.server.verified"))
                .accessibilityIdentifier("jellyfin.login.server-verified")
        }
    }

    private var serverCard: some View {
        HStack(spacing: 12) {
            serverBadge
            VStack(alignment: .leading, spacing: 2) {
                Text(model.discoveredServer?.info.serverName ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(serverLineLimit)
                Text(model.discoveredServer?.serverURL.absoluteString ?? "")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(serverLineLimit)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("jellyfin.login.verified-url")
            }
            Spacer(minLength: 0)
            if !model.isServerLocked {
                Button {
                    model.changeServer()
                } label: {
                    Text(JellyfinStrings.string("login.server.change"))
                        .font(.subheadline)
                        .jellyfinLink(isDisabled: model.isBusy)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .disabled(model.isBusy)
                .accessibilityLabel(JellyfinStrings.string("login.server.change.label"))
                .accessibilityIdentifier("jellyfin.login.change-server")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .jellyfinCard()
    }

    private var credentials: some View {
        VStack(spacing: 0) {
            TextField(JellyfinStrings.string("login.username"), text: $model.username)
                .authUsernameInput()
                .authPlainTextField()
                .submitLabel(.next)
                .focused($focusedField, equals: .username)
                .onSubmit { focusedField = .password }
                .padding(.horizontal, 16)
                .frame(minHeight: JellyfinAuthMetrics.rowHeight)
                .accessibilityIdentifier("jellyfin.login.username")
            JellyfinHairline()
            passwordRow
        }
        .jellyfinCard(isField: true)
    }

    private var passwordRow: some View {
        HStack(spacing: 4) {
            Group {
                if isPasswordVisible {
                    TextField(JellyfinStrings.string("login.password"), text: $model.password)
                } else {
                    SecureField(JellyfinStrings.string("login.password"), text: $model.password)
                }
            }
            .authPasswordInput()
            .authPlainTextField()
            .submitLabel(.go)
            .focused($focusedField, equals: .password)
            .onSubmit { model.signIn() }
            .accessibilityIdentifier("jellyfin.login.password")
            JellyfinIconButton(
                systemImage: isPasswordVisible ? "eye.slash" : "eye",
                accessibilityLabel: isPasswordVisible
                    ? JellyfinStrings.string("login.password.hide")
                    : JellyfinStrings.string("login.password.show"),
            ) {
                togglePasswordVisibility()
            }
            .accessibilityIdentifier("jellyfin.login.password-visibility")
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: JellyfinAuthMetrics.rowHeight)
    }

    private var quickConnectButton: some View {
        Button {
            focusedField = nil
            model.startQuickConnect()
        } label: {
            Text(JellyfinStrings.string("login.quickConnect"))
                .font(.subheadline.weight(.semibold))
                .jellyfinLink(isDisabled: model.isBusy)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .disabled(model.isBusy)
        .accessibilityIdentifier("jellyfin.login.quick-connect")
    }

    /// Swapping the field drops focus, so put it back if the user was typing.
    private func togglePasswordVisibility() {
        let wasFocused = focusedField == .password
        isPasswordVisible.toggle()
        if wasFocused {
            Task { focusedField = .password }
        }
    }
}

// MARK: - Shared pieces

extension JellyfinLoginView {
    private func errorFooter(_ message: String) -> some View {
        JellyfinFooter(text: message, systemImage: "exclamationmark.circle", tone: .error)
            .accessibilityIdentifier("jellyfin.login.error")
    }

    private var unencryptedFooter: some View {
        JellyfinFooter(
            text: JellyfinStrings.string("login.server.unencrypted.notice"),
            systemImage: "lock.open.fill",
            tone: .warning,
        )
        .accessibilityIdentifier("jellyfin.login.unencrypted-notice")
    }

    /// Without the reason, being sent back here looks like a random sign-out.
    @ViewBuilder private var expiredFooter: some View {
        if let message = model.expiredMessage {
            JellyfinFooter(text: message, systemImage: "clock.badge.exclamationmark")
                .accessibilityIdentifier("jellyfin.login.session-expired")
        }
    }

    private func primaryButton(
        title: String,
        busyTitle: String,
        isBusy: Bool,
        action: @escaping () -> Void,
    ) -> some View {
        Button {
            focusedField = nil
            action()
        } label: {
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(isBusy ? busyTitle : title)
            }
        }
        .buttonStyle(
            JellyfinPrimaryButtonStyle(
                fill: model.configuration.accentColor,
                label: model.configuration.onAccentColor,
            ),
        )
    }
}
