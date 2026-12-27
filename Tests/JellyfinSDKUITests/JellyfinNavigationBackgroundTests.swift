#if canImport(UIKit)
@testable import JellyfinSDKUI
import SwiftUI
import Testing
import UIKit

/// The remover that iOS 17 and tvOS use, inside a host that has a background of its own.
@MainActor
struct JellyfinNavigationBackgroundTests {
    private typealias Remover = NavigationBackgroundRemover

    private func controller(_ color: UIColor) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = color
        return controller
    }

    private func embed(_ child: UIViewController, in parent: UIViewController) {
        parent.addChild(child)
        parent.view.addSubview(child.view)
        child.didMove(toParent: parent)
    }

    private func appear(_ controller: UIViewController) {
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
    }

    @Test func clearingEndsAtTheNavigationStackAndIsUndone() {
        let (host, content) = (controller(.red), controller(.green))
        let stack = UINavigationController(rootViewController: content)
        stack.view.backgroundColor = .blue
        embed(stack, in: host)
        let remover = Remover.Controller()
        remover.view.backgroundColor = .yellow
        embed(remover, in: content)

        // Appearing twice must not forget what was there first.
        appear(remover)
        appear(remover)

        #expect([remover.view, content.view, stack.view].allSatisfy { $0?.backgroundColor == .clear })
        #expect(host.view.backgroundColor == .red)

        Remover.dismantleUIViewController(remover, coordinator: ())

        #expect(remover.view.backgroundColor == .yellow)
        #expect(content.view.backgroundColor == .green)
        #expect(stack.view.backgroundColor == .blue)
        #expect(host.view.backgroundColor == .red)
    }

    @Test func withoutANavigationStackTheHostsViewsAreLeftAlone() {
        let (host, content) = (controller(.red), controller(.green))
        embed(content, in: host)
        let remover = Remover.Controller()
        embed(remover, in: content)

        appear(remover)

        #expect(remover.view.backgroundColor == .clear)
        #expect(content.view.backgroundColor == .green)
        #expect(host.view.backgroundColor == .red)

        Remover.dismantleUIViewController(remover, coordinator: ())

        #expect(remover.view.backgroundColor == nil)
    }

    @Test func showingAndRemovingAScreenKeepsTheHostsBackground() {
        let host = controller(.red)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        let screen = UIHostingController(rootView: NavigationStack { Color.clear.background(Remover()) })

        embed(screen, in: host)
        screen.view.frame = host.view.bounds
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        #expect(host.view.backgroundColor == .red)

        screen.willMove(toParent: nil)
        screen.view.removeFromSuperview()
        screen.removeFromParent()
        window.layoutIfNeeded()
        #expect(host.view.backgroundColor == .red)
    }
}
#endif
