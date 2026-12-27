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

/// A view drawn to 8-bit sRGB pixels, first row at the top.
struct Bitmap {
    struct Pixel {
        let red: Int
        let green: Int
        let blue: Int
        let alpha: Int
    }

    let width: Int
    let height: Int
    private let bytes: [UInt8]

    @MainActor
    init?(_ view: some View, scale: CGFloat = 2) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let (width, height) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    subscript(column: Int, row: Int) -> Pixel {
        let start = (row * width + column) * 4
        return Pixel(
            red: Int(bytes[start]),
            green: Int(bytes[start + 1]),
            blue: Int(bytes[start + 2]),
            alpha: Int(bytes[start + 3]),
        )
    }
}
