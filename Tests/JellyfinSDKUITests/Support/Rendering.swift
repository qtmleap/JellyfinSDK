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

/// Draws a view in a real hosting hierarchy, which `ImageRenderer` does not do for navigation, scrolling and text fields.
@MainActor
func snapshot(_ view: some View, isDark: Bool = false) -> Bitmap? {
    let frame = CGRect(x: 0, y: 0, width: 400, height: 800)
    let view = view.environment(\.colorScheme, isDark ? .dark : .light)
    #if canImport(UIKit)
    let window = UIWindow(frame: frame)
    window.overrideUserInterfaceStyle = isDark ? .dark : .light
    window.rootViewController = UIHostingController(rootView: view)
    window.isHidden = false
    defer { window.isHidden = true }
    window.layoutIfNeeded()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: frame.size, format: format)
        .image { window.layer.render(in: $0.cgContext) }.cgImage.flatMap { Bitmap($0) }
    #elseif canImport(AppKit)
    let host = NSHostingView(rootView: view)
    host.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    host.frame = frame
    host.layoutSubtreeIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
    host.cacheDisplay(in: host.bounds, to: rep)
    return rep.cgImage.flatMap { Bitmap($0) }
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
        guard let image = renderer.cgImage else { return nil }
        self.init(image)
    }

    init?(_ image: CGImage) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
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

    func count(where predicate: (Pixel) -> Bool) -> Int {
        bytes.withUnsafeBufferPointer { bytes in
            stride(from: 0, to: bytes.count, by: 4).count { start in
                predicate(Pixel(
                    red: Int(bytes[start]), green: Int(bytes[start + 1]), blue: Int(bytes[start + 2]),
                    alpha: Int(bytes[start + 3]),
                ))
            }
        }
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
