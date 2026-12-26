import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Puts a view in a real hosting hierarchy and lays it out, which is what evaluates the nested bodies.
@MainActor
func render(_ view: some View) {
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
final class Counter {
    var hits = 0
}

/// An app icon that records that it was really drawn.
struct ProbeIcon: View {
    let renders: Counter

    var body: some View {
        renders.hits += 1
        return Color.clear
    }
}
