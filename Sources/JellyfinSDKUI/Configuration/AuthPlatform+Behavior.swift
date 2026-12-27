import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

@MainActor
extension AuthPlatform {
    /// Speaks `message` with VoiceOver.
    /// - Parameter isUrgent: Neither a focus change nor another announcement cuts it off.
    static func announce(_ message: String, isUrgent: Bool = false) {
        var announcement = AttributedString(message)
        announcement.accessibilitySpeechAnnouncementPriority = isUrgent ? .high : .default
        AccessibilityNotification.Announcement(announcement).post()
    }
}

extension View {
    /// Escape on a hardware keyboard. tvOS has the Menu button instead.
    func authCancelShortcut(isEnabled: Bool = true) -> some View {
        #if os(tvOS)
        self
        #else
        keyboardShortcut(isEnabled ? .cancelAction : nil)
        #endif
    }

    /// `NavigationStack` puts an opaque system background behind its content, which would hide the app's own.
    @ViewBuilder
    func authClearsNavigationBackground(_ isClear: Bool) -> some View {
        #if os(macOS)
        self
        #elseif os(tvOS)
        if isClear {
            background(NavigationBackgroundRemover())
        } else {
            self
        }
        #else
        if !isClear {
            self
        } else if #available(iOS 18, *) {
            containerBackground(.clear, for: .navigation)
        } else {
            background(NavigationBackgroundRemover())
        }
        #endif
    }
}

#if !os(macOS)
/// For iOS 17 and tvOS, where `containerBackground(_:for:)` does not reach the navigation stack.
struct NavigationBackgroundRemover: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        private struct Original {
            weak var view: UIView?
            let color: UIColor?
        }

        /// The views made clear, with the color each one had before.
        private var originals: [Original] = []

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            clearBackgrounds()
        }

        func restoreBackgrounds() {
            for original in originals {
                original.view?.backgroundColor = original.color
            }
            originals = []
        }

        private func clearBackgrounds() {
            for view in viewsToClear {
                // Appearing again must not record the clear color as the original one.
                if !originals.contains(where: { $0.view === view }) {
                    originals.append(Original(view: view, color: view.backgroundColor))
                }
                view.backgroundColor = .clear
            }
        }

        /// This view and those up to the navigation stack. What lies beyond belongs to the app, so without a stack to
        /// end at, only this view.
        private var viewsToClear: [UIView] {
            var views: [UIView] = [view]
            var ancestor = parent
            while let current = ancestor {
                views.append(current.view)
                if current is UINavigationController { return views }
                ancestor = current.parent
            }
            return [view]
        }
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator _: ()) {
        controller.restoreBackgrounds()
    }

    func makeUIViewController(context _: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_: Controller, context _: Context) {}
}
#endif
