@testable import JellyfinSDKUI
import SwiftUI
import Testing

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// A missing asset draws nothing and only logs, so these look at the pixels.
@MainActor
struct JellyfinBrandAssetTests {
    @Test func theOfficialIconIsInTheModuleBundle() {
        #if canImport(UIKit)
        let image = UIImage(named: "JellyfinIcon", in: .module, compatibleWith: nil)
        #elseif canImport(AppKit)
        let image = Bundle.module.image(forResource: "JellyfinIcon")
        #endif
        #expect(image?.size == CGSize(width: 512, height: 512))
    }

    /// The tile behind the icon is opaque and gray, so only the colors of the logo prove that it was drawn.
    @Test func theBrandLockupDrawsTheOfficialIconInItsColors() throws {
        let bitmap = try #require(Bitmap(
            JellyfinBrandLockup { Color.clear }
                .environment(\.layoutDirection, .leftToRight),
        ))
        var purple: [Int] = []
        var blue: [Int] = []
        for row in 0 ..< bitmap.height {
            for column in 0 ..< bitmap.width {
                let pixel = bitmap[column, row]
                if pixel.red > pixel.green + 40, pixel.blue > pixel.green + 40 { purple.append(column) }
                if pixel.blue > pixel.red + 80, pixel.green > pixel.red + 40 { blue.append(column) }
            }
        }
        try #require(purple.count > 100)
        try #require(blue.count > 100)

        // The gradient runs from purple to blue, inside the 30 pt icon centered in the trailing 48 pt tile.
        let columns = purple + blue
        #expect(purple.reduce(0, +) / purple.count < blue.reduce(0, +) / blue.count)
        #expect(try #require(columns.min()) >= bitmap.width - 39 * 2)
        #expect(try #require(columns.max()) < bitmap.width - 9 * 2)
    }

    /// `JellyfinMark` repeats the geometry of the asset by hand; this keeps the two from drifting apart.
    @Test(arguments: [true, false])
    func theMarkCoversTheSamePixelsAsTheOfficialIcon(eoFill: Bool) throws {
        let icon = try #require(Bitmap(
            Image("JellyfinIcon", bundle: .module).resizable().scaledToFit().frame(width: 128, height: 128),
        ))
        let mark = try #require(Bitmap(
            JellyfinMark().fill(.black, style: FillStyle(eoFill: eoFill)).frame(width: 128, height: 128),
        ))
        try #require(icon.width == mark.width && icon.height == mark.height)

        var covered = 0
        var different = 0
        for row in 0 ..< icon.height {
            for column in 0 ..< icon.width {
                let alphas = (icon[column, row].alpha, mark[column, row].alpha)
                if alphas.0 > 127 { covered += 1 }
                if abs(alphas.0 - alphas.1) > 64 { different += 1 }
            }
        }
        #expect(covered > icon.width * icon.height / 4)
        #expect(different < covered / 200, "\(different) of \(covered) pixels differ")
    }
}
