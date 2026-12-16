// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KinemaWidgetSupport",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .tvOS(.v17)
    ],
    products: [
        .library(name: "KinemaWidgetSupport", targets: ["KinemaWidgetSupport"])
    ],
    targets: [
        .target(name: "KinemaWidgetSupport")
    ]
)
