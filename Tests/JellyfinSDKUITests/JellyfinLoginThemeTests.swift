import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import SwiftUI
import Testing

@MainActor
struct JellyfinLoginThemeTests {
    private static let walnut = Color(.sRGB, red: 0.36, green: 0.22, blue: 0.12)
    private static let maple = Color(.sRGB, red: 0.9, green: 0.75, blue: 0.5)

    private func login(_ theme: JellyfinLoginTheme) -> some View {
        let configuration = JellyfinLoginConfiguration(appName: "Test", accentColor: .gray, theme: theme) { _ in }
        return JellyfinLoginView(configuration: configuration, provider: StubAuthProvider()) { Color.gray }
    }

    private func welcome(_ theme: JellyfinLoginTheme) -> some View {
        JellyfinWelcomeView(slides: [], theme: theme, onConnect: {}, appIcon: { Color.gray })
    }

    private func isClose(_ pixel: Bitmap.Pixel, _ color: Color) -> Bool {
        isClose(to: color)(pixel)
    }

    private func isClose(to color: Color) -> (Bitmap.Pixel) -> Bool {
        let expected = color.resolve(in: EnvironmentValues())
        let (red, green, blue) = (Int(expected.red * 255), Int(expected.green * 255), Int(expected.blue * 255))
        return { abs($0.red - red) <= 24 && abs($0.green - green) <= 24 && abs($0.blue - blue) <= 24 }
    }

    // MARK: - Values

    @Test func theDefaultIsTheLookOfTheSystem() {
        let configuration = JellyfinLoginConfiguration(appName: "Test") { _ in }
        #expect(configuration.theme == .system)
        #expect(JellyfinLoginTheme.system.resolvedScreenBackground == AuthPlatform.groupedBackground)
        #expect(JellyfinLoginTheme.system.resolvedSheetBackground == AuthPlatform.groupedBackground)
        #expect(JellyfinLoginTheme.system.resolvedSurface == AuthPlatform.surface)
    }

    /// Nothing of the app is behind a sheet, so a transparent one would only show the system's color by accident.
    @Test func theSheetFollowsTheScreenUnlessThatIsClear() {
        #expect(JellyfinLoginTheme(screenBackground: Self.walnut).resolvedSheetBackground == Self.walnut)
        #expect(JellyfinLoginTheme(screenBackground: .clear).resolvedSheetBackground == AuthPlatform.groupedBackground)
        let both = JellyfinLoginTheme(screenBackground: .clear, sheetBackground: Self.maple)
        #expect(both.resolvedSheetBackground == Self.maple)
    }

    // MARK: - Pixels

    @Test func theScreenBackgroundIsDrawn() throws {
        let theme = JellyfinLoginTheme(screenBackground: Self.walnut)
        for bitmap in try [#require(snapshot(login(theme))), #require(snapshot(welcome(theme)))] {
            #expect(isClose(bitmap[4, bitmap.height / 2], Self.walnut), "\(bitmap[4, bitmap.height / 2])")
        }
    }

    @Test func aClearBackgroundShowsWhatTheAppDrawsBehindIt() throws {
        let theme = JellyfinLoginTheme(screenBackground: .clear)
        let screens: [AnyView] = [AnyView(login(theme)), AnyView(welcome(theme))]
        for screen in screens {
            let bitmap = try #require(snapshot(ZStack {
                Self.walnut.ignoresSafeArea()
                screen
            }))
            for row in [bitmap.height / 4, bitmap.height / 2, bitmap.height - 8] {
                #expect(isClose(bitmap[4, row], Self.walnut), "row \(row): \(bitmap[4, row])")
            }
        }
    }

    @Test func surfaceBorderAndTextTakeTheirColors() throws {
        let plain = JellyfinLoginTheme(screenBackground: .white, surface: .white)
        let theme = JellyfinLoginTheme(
            screenBackground: .white, surface: Self.maple, fieldBorder: .blue, primaryText: .red, secondaryText: .green,
        )
        let (before, after) = try (#require(snapshot(login(plain))), #require(snapshot(login(theme))))
        func counts(_ bitmap: Bitmap) -> [Int] {
            [
                bitmap.count(where: isClose(to: Self.maple)),
                bitmap.count { $0.blue > $0.red + 100 && $0.blue > $0.green + 60 },
                bitmap.count { $0.red > $0.green + 120 && $0.red > $0.blue + 100 },
                bitmap.count { $0.green > $0.red + 80 && $0.green > $0.blue + 60 },
            ]
        }
        // The Jellyfin icon and the system's own green and red contribute to both.
        let (old, new) = (counts(before), counts(after))
        #expect(zip(old, new).allSatisfy { $1 > $0 + 20 }, "\(old) → \(new)")
    }

    /// Coloring the text must not make links look like text.
    @Test func linksKeepTheAccentColor() throws {
        let configuration = try JellyfinLoginConfiguration(
            appName: "Test", accentColor: .red,
            theme: JellyfinLoginTheme(screenBackground: .white, primaryText: .black, secondaryText: .black),
            mode: .reauthenticate(server: Fixtures.info(), serverURL: #require(URL(string: "https://nas"))),
        ) { _ in }
        let view = JellyfinLoginView(configuration: configuration, provider: StubAuthProvider()) { Color.gray }
        let bitmap = try #require(snapshot(view))
        #expect(bitmap.count { $0.red > $0.green + 120 && $0.red > $0.blue + 100 } > 40)
    }

    // MARK: - Secondary text

    private static let red = Color(.sRGB, red: 1, green: 0, blue: 0)
    private static let green = Color(.sRGB, red: 0, green: 0.6, blue: 0)
    private static let inks = JellyfinLoginTheme(
        screenBackground: .white, sheetBackground: .white, surface: .white, primaryText: red, secondaryText: green,
    )

    /// How much is drawn in either ink. Judged by hue, as thin glyphs hardly have a pixel of the full color.
    private func inkCounts(_ view: some View) throws -> (secondary: Int, primary: Int) {
        let bitmap = try #require(snapshot(view))
        return (
            bitmap.count { $0.green > $0.red + 40 && $0.green > $0.blue + 40 },
            bitmap.count { $0.red > $0.green + 40 && $0.red > $0.blue + 40 },
        )
    }

    /// A `Text` drew `.secondary` as the primary color at half strength, which is too faint to read on many backgrounds.
    @Test func theSignInSubtitleIsNotADimmedPrimaryText() throws {
        func login(subtitle: String) -> some View {
            let configuration = JellyfinLoginConfiguration(
                appName: "Test", subtitle: subtitle, accentColor: .gray, theme: Self.inks,
            ) { _ in }
            return JellyfinLoginView(configuration: configuration, provider: StubAuthProvider()) { Color.gray }
        }
        let without = try inkCounts(login(subtitle: " "))
        let with = try inkCounts(login(subtitle: String(repeating: "MMMM ", count: 6)))
        #expect(with.secondary > without.secondary + 100, "\(without) → \(with)")
        #expect(with.primary <= without.primary + 20, "\(without) → \(with)")
    }

    @Test func theWelcomeCaptionTakesTheSecondaryColor() throws {
        let slide = JellyfinWelcomeSlide(id: "1", visual: .appIcon, title: " ", subtitle: "MMMM MMMM MMMM")
        let view = JellyfinWelcomeView(
            slides: [slide], accentColor: .gray, theme: Self.inks, onConnect: {}, appIcon: { Color.gray },
        )
        let ink = try inkCounts(view)
        #expect(ink.secondary > 100 && ink.primary <= 20, "\(ink)")
    }

    @Test func theQuickConnectSheetTakesTheSecondaryColor() throws {
        let configuration = JellyfinLoginConfiguration(appName: "Test", accentColor: .gray, theme: Self.inks) { _ in }
        let model = JellyfinLoginModel(configuration: configuration, provider: StubAuthProvider())
        let closeButton = try inkCounts(JellyfinQuickConnectSheet(model: model))
        #expect(closeButton.secondary > 5, "\(closeButton)")
        model.discoveredServer = Fixtures.server()
        let server = try inkCounts(JellyfinQuickConnectSheet(model: model))
        #expect(server.secondary > closeButton.secondary + 40, "\(closeButton) → \(server)")
        #expect(server.primary <= closeButton.primary + 20, "\(closeButton) → \(server)")
        model.quickConnect = JellyfinQuickConnectState(phase: .requesting)
        let progress = try inkCounts(JellyfinQuickConnectSheet(model: model))
        #expect(progress.secondary > server.secondary + 20, "\(server) → \(progress)")
        model.quickConnect = JellyfinQuickConnectState(phase: .waiting, code: "123456")
        let hint = try inkCounts(JellyfinQuickConnectSheet(model: model))
        #expect(hint.secondary > progress.secondary + 40, "\(progress) → \(hint)")
    }

    @Test func footersAndIconButtonsTakeTheSecondaryColor() throws {
        let parts: [AnyView] = [
            AnyView(JellyfinFooter(text: "MMMM MMMM MMMM")),
            AnyView(JellyfinIconButton(systemImage: "square.fill", accessibilityLabel: "", action: {})),
        ]
        for (index, part) in parts.enumerated() {
            let ink = try inkCounts(part.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white).jellyfinThemed(Self.inks))
            #expect(ink.secondary > 40 && ink.primary <= 20, "part \(index): \(ink)")
        }
    }

    /// Without a color of its own, secondary text stays what the system makes of it.
    @Test func withoutASecondaryColorTheSystemDecides() throws {
        func sample(_ view: some View) throws -> Int {
            let view = view.frame(maxWidth: .infinity, maxHeight: .infinity).background(.white)
            return try #require(snapshot(view.jellyfinThemed(.system))).count { $0.red < 200 }
        }
        let text = Text(verbatim: "MMMM MMMM MMMM")
        #expect(try sample(text.jellyfinSecondaryText()) == sample(text.foregroundStyle(.secondary)))
    }

    #if os(macOS)
    private func luminance(_ pixel: Bitmap.Pixel) -> Double {
        func linear(_ value: Int) -> Double {
            let value = Double(value) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(pixel.red) + 0.7152 * linear(pixel.green) + 0.0722 * linear(pixel.blue)
    }

    /// The window and the field have the same color, so the outline alone has to show where to type (WCAG 1.4.11).
    @Test(arguments: [false, true])
    func fieldsStandOutFromTheWindow(isDark: Bool) throws {
        let field = Color.clear.frame(width: 200, height: 50).jellyfinCard(isField: true).padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(JellyfinLoginTheme.system.resolvedScreenBackground)
        let bitmap = try #require(snapshot(field, isDark: isDark))
        let row = bitmap.height / 2
        let window = luminance(bitmap[4, row])
        #expect(isDark ? window < 0.1 : window > 0.7, "the appearance was not applied")
        let contrast = (0 ..< bitmap.width).map { column in
            let edge = luminance(bitmap[column, row])
            return (max(edge, window) + 0.05) / (min(edge, window) + 0.05)
        }.max() ?? 0
        #expect(contrast >= 3, "\(contrast)")
    }
    #endif
}

struct JellyfinAttributionTests {
    @Test func theCreditNamesAuthorLicenseAndSource() {
        for part in [
            "Jellyfin contributors", JellyfinAttribution.licenseName, JellyfinAttribution.licenseURL.absoluteString,
            JellyfinAttribution.sourceURL.absoluteString,
        ] {
            #expect(JellyfinAttribution.iconCredit.contains(part))
        }
    }
}
