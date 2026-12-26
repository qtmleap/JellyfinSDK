import Foundation
@testable import JellyfinSDKUI
import SwiftUI
import Testing

private let slides = [
    JellyfinWelcomeSlide(id: "app", visual: .appIcon, title: "Native", subtitle: "Made for your devices."),
    JellyfinWelcomeSlide(id: "together", visual: .systemImage("person.2.fill"), title: "Together", subtitle: "Sync."),
]

private enum SecondaryKind: CaseIterable {
    case none, idle, busy
}

@MainActor
struct JellyfinWelcomeViewTests {
    private func view(
        slides: [JellyfinWelcomeSlide] = slides,
        primaryButtonTitle: String? = nil,
        secondary: JellyfinWelcomeSecondaryAction? = nil,
        renders: Counter = Counter(),
        taps: Counter = Counter(),
    ) -> JellyfinWelcomeView<ProbeIcon> {
        JellyfinWelcomeView(
            slides: slides,
            primaryButtonTitle: primaryButtonTitle,
            secondaryAction: secondary,
            onConnect: { taps.hits += 1 },
            appIcon: { ProbeIcon(renders: renders) },
        )
    }

    private func secondary(_ kind: SecondaryKind, taps: Counter) -> JellyfinWelcomeSecondaryAction? {
        switch kind {
            case .none: nil
            case .idle: .tryDemo { taps.hits += 1 }
            case .busy: .tryDemo(isBusy: true) { taps.hits += 1 }
        }
    }

    /// Drawing the screen must not start either way in.
    @Test(arguments: SecondaryKind.allCases)
    private func rendersTheFirstSlideWithoutActing(kind: SecondaryKind) {
        let renders = Counter()
        let taps = Counter()
        let welcome = view(secondary: secondary(kind, taps: taps), renders: renders, taps: taps)

        render(welcome)

        #expect(renders.hits > 0)
        #expect(taps.hits == 0)
        #expect(welcome.isPrimaryDisabled == (kind == .busy))
    }

    @Test func rendersASymbolSlideAndNoSlidesAtAll() {
        let renders = Counter()
        render(view(slides: [slides[1]], renders: renders))
        render(view(slides: [], renders: renders))
        #expect(renders.hits == 0)
    }

    @Test(arguments: [
        ("together", ["app", "together"], "together"),
        ("gone", ["app", "together"], "app"),
        ("", ["app"], "app"),
        ("app", [], ""),
    ])
    func selectionFollowsTheSlides(selection: String, ids: [String], expected: String) {
        #expect(JellyfinWelcomeView<ProbeIcon>.reconciledSelection(selection, ids: ids) == expected)
    }

    @Test func thePagePositionIsSpokenInBothLanguages() throws {
        #expect(
            try Catalog.translations(of: "welcome.page-position %@ %@")
                == ["en": "page %1$@ of %2$@", "ja": "%2$@ページ中%1$@ページ"],
        )
    }

    @Test func thePrimaryButtonConnectsUnderADefaultOrCustomTitle() {
        let taps = Counter()
        let welcome = view(taps: taps)

        #expect(welcome.resolvedPrimaryTitle == JellyfinStrings.string("welcome.connect"))
        #expect(view(primaryButtonTitle: "Sign In").resolvedPrimaryTitle == "Sign In")
        welcome.onConnect()
        #expect(taps.hits == 1)
    }

    @Test func theSecondaryActionSwapsItsTitleWhileBusy() {
        let taps = Counter()
        func action(isBusy: Bool) -> JellyfinWelcomeSecondaryAction {
            JellyfinWelcomeSecondaryAction(title: "Demo", busyTitle: "Signing in", isBusy: isBusy) {
                taps.hits += 1
            }
        }

        #expect(action(isBusy: false).currentTitle == "Demo")
        #expect(action(isBusy: true).currentTitle == "Signing in")
        #expect(action(isBusy: false).accessibilityIdentifier == "login.try-demo")
        action(isBusy: false).action()
        #expect(taps.hits == 1)
    }

    @Test func theDemoShortcutUsesThePackageStrings() {
        let demo = JellyfinWelcomeSecondaryAction.tryDemo {}
        #expect(demo.title == JellyfinStrings.string("welcome.try-demo"))
        #expect(demo.busyTitle == JellyfinStrings.string("welcome.demo-connecting"))
        #expect(!demo.isBusy)
    }

    @Test(arguments: [
        ("welcome.connect", "Connect to Jellyfin", "Jellyfinに接続"),
        ("welcome.try-demo", "Try Demo Server", "デモサーバーを試す"),
        ("welcome.demo-connecting", "Connecting to Demo…", "デモに接続中…"),
    ])
    func welcomeStringsAreTranslated(key: String, english: String, japanese: String) throws {
        #expect(try Catalog.translations(of: key) == ["en": english, "ja": japanese])
    }
}
