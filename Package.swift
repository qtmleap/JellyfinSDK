// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "JellyfinSDK",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "JellyfinSDK", targets: ["JellyfinSDK"]),
        .library(name: "JellyfinSDKUI", targets: ["JellyfinSDKUI"]),
        .library(name: "JellyfinSDKTesting", targets: ["JellyfinSDKTesting"]),
    ],
    dependencies: [
        .package(url: "https://github.com/Alamofire/Alamofire.git", from: "5.10.0"),
        .package(url: "https://github.com/qtmleap/QuantumLeap.git", from: "1.0.2"),
    ],
    targets: [
        .target(
            name: "JellyfinSDK",
            dependencies: [
                .product(name: "Alamofire", package: "Alamofire"),
                // Only the Keychain product: the full QuantumLeap library pulls in iOS-only UI dependencies.
                .product(name: "QuantumLeapKeychain", package: "QuantumLeap"),
            ],
            resources: [.copy("Resources/PrivacyInfo.xcprivacy")],
        ),
        .target(
            name: "JellyfinSDKUI",
            dependencies: ["JellyfinSDK"],
            resources: [.process("Resources")],
        ),
        .target(
            name: "JellyfinSDKTesting",
            dependencies: ["JellyfinSDK"],
        ),
        .testTarget(
            name: "JellyfinSDKTests",
            dependencies: ["JellyfinSDK", "JellyfinSDKTesting"],
        ),
        .testTarget(
            name: "JellyfinSDKUITests",
            dependencies: ["JellyfinSDKUI", "JellyfinSDKTesting"],
        ),
    ],
    swiftLanguageModes: [.v6],
)
