import Foundation
import JellyfinSDK
import JellyfinSDKTesting
@testable import JellyfinSDKUI
import SwiftUI
import Testing

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Puts a view in a real hosting hierarchy and lays it out, which is what evaluates the nested bodies.
@MainActor
private func render(_ view: some View) {
    let frame = CGRect(x: 0, y: 0, width: 400, height: 800)
    #if canImport(UIKit)
    let window = UIWindow(frame: frame)
    window.rootViewController = UIHostingController(rootView: view)
    window.isHidden = false
    window.layoutIfNeeded()
    window.isHidden = true
    #elseif canImport(AppKit)
    let host = NSHostingView(rootView: view)
    host.frame = frame
    host.layoutSubtreeIfNeeded()
    #endif
}

@MainActor
private final class Counter {
    var hits = 0
}

/// An app icon that records that it was really drawn.
private struct ProbeIcon: View {
    let renders: Counter

    var body: some View {
        renders.hits += 1
        return Color.clear
    }
}

// MARK: - Views

private enum DismissKind: CaseIterable {
    case none, later, cancel
}

private enum ModeKind: CaseIterable {
    case standard, reauthenticate
}

@MainActor
struct JellyfinViewSmokeTests {
    private func dismissAction(_ kind: DismissKind, taps: Counter) -> JellyfinLoginConfiguration.DismissAction {
        switch kind {
            case .none: .none
            case .later: .later { taps.hits += 1 }
            case .cancel: .cancel { taps.hits += 1 }
        }
    }

    private func mode(_ kind: ModeKind) -> JellyfinLoginConfiguration.Mode {
        switch kind {
            case .standard:
                .standard()
            case .reauthenticate:
                .reauthenticate(
                    server: Fixtures.info(),
                    serverURL: Fixtures.serverURL,
                    username: "alice",
                    expiredMessage: "Expired",
                )
        }
    }

    /// Showing the screen must not contact the server, sign in or dismiss itself.
    @Test(arguments: ModeKind.allCases, DismissKind.allCases)
    private func theLoginViewRendersWithoutSideEffects(modeKind: ModeKind, dismissKind: DismissKind) {
        let renders = Counter()
        let taps = Counter()
        let sessions = Counter()
        let provider = MockJellyfinAuthProvider()
        let configuration = JellyfinLoginConfiguration(
            appName: "Test",
            dismissButton: dismissAction(dismissKind, taps: taps),
            mode: mode(modeKind),
        ) { _ in sessions.hits += 1 }

        let view = JellyfinLoginView(configuration: configuration, provider: provider) {
            ProbeIcon(renders: renders)
        }
        render(view)

        #expect(renders.hits > 0)
        #expect(view.model.step == (modeKind == .standard ? .server : .signIn))
        #expect(provider.calls.isEmpty)
        #expect(sessions.hits == 0)
        #expect(taps.hits == 0)
    }

    @Test func theBrandLockupDrawsTheAppIcon() {
        let renders = Counter()
        render(JellyfinBrandLockup { ProbeIcon(renders: renders) })
        #expect(renders.hits > 0)
    }

    private func show(_ harness: Harness, expecting phase: JellyfinQuickConnectState.Phase?) {
        #expect(harness.model.quickConnect?.phase == phase)
        let sheet = JellyfinQuickConnectSheet(model: harness.model)
        _ = sheet.body
        render(sheet)
        // Drawing the sheet leaves the attempt where it was.
        #expect(harness.model.quickConnect?.phase == phase)
    }

    @Test func theSheetRendersEveryStepOfASuccessfulAttempt() async {
        let harness = Harness()
        let code = Gate()
        let poll = Gate()
        let host = Gate()
        harness.host.gate = host
        await harness.provider.hold(initiation: 1, at: code)
        await harness.provider.hold(pollsOf: "secret-1", at: poll)
        await harness.provider.script(polls: [.success(.authenticated(Fixtures.session()))])
        await harness.connect()
        show(harness, expecting: nil)

        let task = harness.model.startQuickConnect()
        await code.waitForArrival()
        show(harness, expecting: .requesting)

        await code.open()
        await poll.waitForArrival()
        harness.model.copyCode()
        #expect(harness.model.toastMessage != nil)
        show(harness, expecting: .waiting)

        await poll.open()
        await host.waitForArrival()
        show(harness, expecting: .finalizing)

        await host.open()
        await task?.value
        show(harness, expecting: nil)
    }

    @Test func theSheetRendersExpiryAndFailure() async {
        let expired = Harness(maxPolls: 0)
        await expired.connect()
        await expired.model.startQuickConnect()?.value
        show(expired, expecting: .expired)

        let failed = Harness()
        await failed.provider.script(initiations: [.failure(JellyfinAPIError.timeout)])
        await failed.connect()
        await failed.model.startQuickConnect()?.value
        show(failed, expecting: .failed(message: JellyfinStrings.string("error.timeout")))
    }

    @Test(arguments: [
        CGRect(x: 0, y: 0, width: 32, height: 32),
        CGRect(x: 0, y: 0, width: 300, height: 40),
        CGRect(x: 0, y: 0, width: 40, height: 300),
        CGRect(x: -20, y: 75, width: 64, height: 64),
    ])
    func theMarkScalesIntoItsRectAndKeepsItsHole(rect: CGRect) {
        let path = JellyfinMark().path(in: rect)
        let scale = min(rect.width, rect.height) / 32
        func point(_ horizontal: CGFloat, _ vertical: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + horizontal * scale, y: rect.minY + vertical * scale)
        }

        #expect(!path.isEmpty)
        #expect(rect.insetBy(dx: -0.01, dy: -0.01).contains(path.boundingRect))
        #expect(path.boundingRect.width > 20 * scale)
        #expect(path.contains(point(16, 7), eoFill: true))
        #expect(!path.contains(point(16, 16), eoFill: true))
        #expect(!path.contains(point(2, 2), eoFill: true))
    }
}

// MARK: - String catalog

/// The conversion types a format string applies to each argument, by position from 1. `%%` asks for nothing.
/// More than one type for the same argument is a mistake in the string, and never equal to a correct one.
private func formatSignature(_ text: String) -> [Int: Set<String>] {
    let specifier = /%(?:%|(?:(\d+)\$)?[-+#0]*\d*(?:\.\d+)?((?:hh|h|ll|l|q|z|t|j|L)?[@diouxXfFeEgGaAcCsSp]))/
    var arguments: [Int: Set<String>] = [:]
    var next = 1
    for match in text.matches(of: specifier) {
        guard let type = match.output.2 else { continue }
        let position = match.output.1.flatMap { Int($0) }
        arguments[position ?? next, default: []].insert(String(type))
        // A numbered argument does not move the ones without a number.
        if position == nil { next += 1 }
    }
    return arguments
}

struct JellyfinCatalogAuditTests {
    @Test(arguments: [
        ("plain", [:]),
        ("100%% done", [:]),
        ("%@ of %lld", [1: ["@"], 2: ["lld"]]),
        ("%2$lld of %1$@", [1: ["@"], 2: ["lld"]]),
        ("%1$lld of %2$@", [1: ["lld"], 2: ["@"]]),
        ("%2$@", [2: ["@"]]),
        ("%1$@, %1$@", [1: ["@"]]),
        ("%2$@, %2$@ of %1$lld", [1: ["lld"], 2: ["@"]]),
        ("%1$@ of %1$lld", [1: ["@", "lld"]]),
        ("%.2f%%", [1: ["f"]]),
    ] as [(String, [Int: Set<String>])])
    func formatSignaturesAreRead(text: String, expected: [Int: Set<String>]) {
        #expect(formatSignature(text) == expected)
    }

    /// Unlike `Catalog.translations`, this drops nothing: an entry without a plain string unit fails here.
    @Test func everyEntryIsCompleteAndTakesTheSameArguments() throws {
        let data = try Data(contentsOf: Catalog.url)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        #expect(!strings.isEmpty)

        for (key, value) in strings {
            let entry = try #require(value as? [String: Any], "\(key) is not an entry")
            #expect(entry["extractionState"] as? String != "stale", "\(key) is stale")
            let localizations = try #require(
                entry["localizations"] as? [String: Any],
                "\(key) has no localizations",
            )
            for language in ["en", "ja"] {
                let localization = localizations[language] as? [String: Any]
                let unit = try #require(
                    localization?["stringUnit"] as? [String: String],
                    "\(key) has no \(language) string",
                )
                #expect(unit["state"] == "translated", "\(key) \(language) is \(unit["state"] ?? "without state")")
                let text = try #require(unit["value"], "\(key) has no \(language) value")
                #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(key) \(language) is blank")
                #expect(formatSignature(text) == formatSignature(key), "\(key) \(language) takes other arguments")
            }
        }
    }
}
