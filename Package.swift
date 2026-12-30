// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TrayKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        // A tray's rules: which showing is current, what holds it open, a
        // drag's verdict, whose height counts. Foundation only, so its tests
        // run anywhere.
        .library(name: "TrayCore", targets: ["TrayCore"]),
        // The floating inset tray in SwiftUI: small sheets that size to their
        // words, tall ones that step through pages, confirmations over both.
        .library(name: "TrayKit", targets: ["TrayKit"]),
    ],
    targets: [
        .target(name: "TrayCore"),
        .target(name: "TrayKit", dependencies: ["TrayCore"]),
        .testTarget(name: "TrayCoreTests", dependencies: ["TrayCore"]),
    ],
    swiftLanguageModes: [.v5]
)
