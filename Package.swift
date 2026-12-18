// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "FalciotCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "FalciotDates", targets: ["FalciotDates"]),
        .library(name: "FalciotBusinessCentral", targets: ["FalciotBusinessCentral"])
    ],
    targets: [
        .target(name: "FalciotDates"),
        .target(name: "FalciotBusinessCentral"),
        .testTarget(name: "FalciotCoreTests", dependencies: ["FalciotDates", "FalciotBusinessCentral"])
    ]
)
