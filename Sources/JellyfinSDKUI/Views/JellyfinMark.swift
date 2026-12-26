import SwiftUI

/// Jellyfin's triangle drawn on a 32×32 grid. Fill with `FillStyle(eoFill: true)` to cut out the middle.
public struct JellyfinMark: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 32
        func point(_ horizontal: CGFloat, _ vertical: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + horizontal * scale, y: rect.minY + vertical * scale)
        }
        var path = Path()
        path.move(to: point(16, 3.5))
        path.addCurve(to: point(5.4, 22.9), control1: point(12.7, 3.5), control2: point(3.8, 19.6))
        path.addCurve(to: point(26.6, 22.9), control1: point(7, 26.2), control2: point(25, 26.2))
        path.addCurve(to: point(16, 3.5), control1: point(28.2, 19.6), control2: point(19.3, 3.5))
        path.closeSubpath()
        path.move(to: point(16, 11.4))
        path.addCurve(to: point(21, 20.3), control1: point(17.8, 11.4), control2: point(21.8, 18.7))
        path.addCurve(to: point(11, 20.3), control1: point(20.2, 21.9), control2: point(11.8, 21.9))
        path.addCurve(to: point(16, 11.4), control1: point(10.2, 18.7), control2: point(14.2, 11.4))
        path.closeSubpath()
        return path
    }
}
