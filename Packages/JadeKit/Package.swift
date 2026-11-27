// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "JadeKit",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [
        .library(name: "JellyfinKit", targets: ["JellyfinKit"]),
        .library(name: "JadeCore", targets: ["JadeCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(name: "JellyfinKit"),
        .target(name: "JadeCore", dependencies: [
            "JellyfinKit",
            .product(name: "GRDB", package: "GRDB.swift"),
        ]),
        .testTarget(name: "JadeKitSmokeTests", dependencies: ["JellyfinKit", "JadeCore"]),
        .testTarget(name: "JellyfinKitTests", dependencies: ["JellyfinKit"]),
        .testTarget(name: "JadeCoreTests", dependencies: [
            "JadeCore", "JellyfinKit",
            .product(name: "GRDB", package: "GRDB.swift"),
        ]),
    ]
)
