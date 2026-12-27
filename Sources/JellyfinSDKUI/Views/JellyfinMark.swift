import SwiftUI

/// The official Jellyfin mark as a single-color shape: an outer triangle, its cutout and the inner triangle.
///
/// The coordinates are those of `icon-transparent.svg` in jellyfin/jellyfin-ux, on its 512×512 grid
/// (© Jellyfin contributors, CC BY-SA 4.0; see `JellyfinAttribution`). The cutout winds the other way, so both fill rules draw the same mark.
public struct JellyfinMark: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 512
        func point(_ horizontal: CGFloat, _ vertical: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + horizontal * scale, y: rect.minY + vertical * scale)
        }
        var path = Path()
        // Outer triangle
        path.move(to: point(256, 23.3))
        path.addCurve(to: point(26.4, 443.4), control1: point(194.4, 23.3), control2: point(-3.8, 382.7))
        path.addCurve(to: point(485.6, 443.4), control1: point(56.6, 504.1), control2: point(455.7, 503.4))
        path.addCurve(to: point(256, 23.3), control1: point(515.5, 383.4), control2: point(317.6, 23.3))
        path.closeSubpath()
        // Cutout
        path.move(to: point(406.5, 390.8))
        path.addCurve(to: point(105.6, 390.8), control1: point(386.9, 430.1), control2: point(125.4, 430.6))
        path.addCurve(to: point(256, 115.5), control1: point(85.8, 351), control2: point(215.7, 115.5))
        path.addCurve(to: point(406.5, 390.8), control1: point(296.3, 115.5), control2: point(426.1, 351.4))
        path.closeSubpath()
        // Inner triangle
        path.move(to: point(256, 201.6))
        path.addCurve(to: point(179.8, 341), control1: point(235.6, 201.6), control2: point(169.8, 320.9))
        path.addCurve(to: point(332.2, 341), control1: point(189.8, 361.1), control2: point(322.3, 360.9))
        path.addCurve(to: point(256, 201.6), control1: point(342.1, 321.1), control2: point(276.5, 201.6))
        path.closeSubpath()
        return path
    }
}
