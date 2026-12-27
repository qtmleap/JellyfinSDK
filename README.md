# JellyfinSDK

A Swift 6 client for [Jellyfin](https://jellyfin.org) servers, with a ready-made sign-in flow for iOS 17, tvOS 17 and
macOS 14 or later.

| Product | Contents |
|---|---|
| `JellyfinSDK` | Server discovery, sign-in, account storage and typed REST requests |
| `JellyfinSDKUI` | SwiftUI screens for the welcome page, sign-in and Quick Connect, in English and Japanese |
| `JellyfinSDKTesting` | Mocks and stubs for the tests of your app |

## Installation

```swift
.package(url: "https://github.com/qtmleap/JellyfinSDK.git", from: "0.4.0")
```

The package depends on [Alamofire](https://github.com/Alamofire/Alamofire) and on the Keychain product of
`qtmleap/QuantumLeap`. The latter is a private repository, so resolving the package needs access to it.

## Signing in

```swift
let client = JellyfinClient(
    metadata: DefaultJellyfinDeviceMetadataProvider(clientName: "My App", deviceIdKey: "deviceId"),
)
let store = JellyfinCredentialStore(
    secrets: SecureKeychainSecretStore(service: "com.example.myapp", accessibility: .afterFirstUnlockThisDeviceOnly),
)
let auth = JellyfinAuthService(client: client, store: store)

// At launch: activates the account of the last session, or returns nil when signed out.
let account = try await auth.restore()
```

Show the sign-in screen when there is no account. A login is stored and becomes active with `install(_:)`:

```swift
JellyfinLoginView(
    configuration: JellyfinLoginConfiguration(appName: "My App") { session in
        try await auth.install(session)
    },
    provider: auth,
) {
    Image("AppLogo").resizable()
}
```

Afterwards `client` sends requests as that user, for example `try await client.items(JellyfinItemsQuery())`. Use
`auth.switchAccount(to:)` to change accounts and `auth.signOut(_:)` to remove one. Signing out only affects the client of
that service, and only while it uses that very account; other clients that share the store keep their session.

### Quick Connect

The sign-in screen offers Quick Connect when the server has it enabled, and does the rest itself. For your own screen, use
`JellyfinLoginModel` with `JellyfinQuickConnectSheet`:

- `startQuickConnect()` requests a code and polls until it is approved. It returns the `Task` that does so.
- `dismissQuickConnect()` stops, and so does cancelling that task. Both leave the model ready for another attempt.
- Once the code is approved, `onAuthenticated` runs to its end.

## HTTPS and plain HTTP

Over plain HTTP, anyone on the way can read the password and the access token.

| Typed address | What is tried |
|---|---|
| `https://…` | HTTPS only |
| Public host without a scheme | HTTPS only |
| Local host without a scheme | HTTPS, then HTTP if nothing there speaks TLS |
| `http://…` | HTTP, or HTTPS if the server redirects there on the same host |

A server whose certificate is not trusted fails with `JellyfinAPIError.untrustedCertificate` and is never contacted over
HTTP. Redirects to another host or from HTTPS to HTTP are refused. The sign-in screen shows a warning instead of the green
checkmark for a server without encryption.

An attacker inside the local network can block HTTPS and so provoke the fallback for a local host. Rule that out with a
policy:

```swift
JellyfinAuthService(client: client, store: store, insecureConnectionPolicy: .forbidden)
```

| `JellyfinInsecureConnectionPolicy` | Plain HTTP |
|---|---|
| `.allowed` (default) | As in the table above |
| `.localNetworkOnly` | Only for local and VPN addresses |
| `.forbidden` | Never |

The policy covers discovery and sign-in. Accounts that are already stored keep working.

### Info.plist

App Transport Security blocks plain HTTP unless the app allows it, which is reported as `.insecureConnectionBlocked`.
`NSAllowsLocalNetworking` covers `.local` names, names without a dot and IP addresses in the local network:

```xml
<key>NSAppTransportSecurity</key>
<dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
</dict>
<key>NSLocalNetworkUsageDescription</key>
<string>Connects to the Jellyfin server in your home network.</string>
```

If the user denies access to the local network, requests fail with `.localNetworkDenied`.

## Theming

`accentColor` and `onAccentColor` color the buttons. `JellyfinLoginTheme` replaces the system's backgrounds, surfaces and
text colors; whatever is left out keeps the system's look. With `.clear`, the app's own background shows through:

```swift
let theme = JellyfinLoginTheme(
    screenBackground: .clear,
    sheetBackground: Color("Walnut"),
    surface: Color("WalnutLight"),
    fieldBorder: Color("Maple"),
    primaryText: Color("Cream"),
    secondaryText: Color("CreamDimmed"),
)

ZStack {
    LinearGradient(colors: [Color("Walnut"), .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
    JellyfinLoginView(
        configuration: JellyfinLoginConfiguration(appName: "My App", theme: theme) { try await auth.install($0) },
        provider: auth,
    ) {
        Image("AppLogo").resizable()
    }
}
```

`JellyfinWelcomeView` takes the same `theme`.

## Migrating from 0.3

Calls written for 0.3.2 compile unchanged. A `switch` over `JellyfinAPIError` without a `default` needs the new cases:

| New case | Before |
|---|---|
| `.untrustedCertificate` | `.sslError`, which now only means that TLS could not be negotiated |
| `.insecureConnectionBlocked` | `.transportError(code: "NSURLErrorDomain#-1022")` |
| `.localNetworkDenied` | `.networkUnavailable` or `.transportError` |

None of them is transient: trying again does not help until the user or the server changes something.

`signOut(_:)` used to disconnect the client whenever the account was the store's current one. It now looks at the login of
the client itself.

## Privacy

The package includes a privacy manifest. It declares `UserDefaults` (reason `CA92.1`) for the list of accounts and the
device ID. Access tokens are kept in the Keychain. An app that passes the `UserDefaults` of an app group has to declare
`1C8F.1` in its own manifest.

## License and attribution

The code is available under the [MIT license](LICENSE).

The Jellyfin icon in `JellyfinSDKUI`, including the shape `JellyfinMark`, is not covered by it: © Jellyfin contributors,
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), from
[jellyfin/jellyfin-ux](https://github.com/jellyfin/jellyfin-ux). An app that shows the icon has to give that credit, for
which `JellyfinAttribution.iconCredit` holds the text.

This project is not affiliated with the Jellyfin project.
