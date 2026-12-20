// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "FalciotCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "FalciotUI", targets: ["FalciotUI"]),
        .library(name: "FalciotOpenAPI", targets: ["FalciotOpenAPI"]),
        .library(name: "FalciotDates", targets: ["FalciotDates"]),
        .library(name: "FalciotBusinessCentral", targets: ["FalciotBusinessCentral"])
    ],
    dependencies: [.package(url: "https://github.com/jpsim/Yams.git", from: "5.4.0")],
    targets: [
        .target(name: "FalciotUI"),
        .target(name: "FalciotOpenAPI", dependencies: ["Yams"]),
        .target(name: "FalciotDates"),
        .target(name: "FalciotBusinessCentral"),
        .testTarget(name: "FalciotCoreTests", dependencies: ["FalciotOpenAPI", "FalciotDates", "FalciotBusinessCentral"])
    ]
)
