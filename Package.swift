// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "iSlotIt",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(name: "iSlotItStore", targets: ["iSlotItStore", "iSlotItDomain"]),
        .library(name: "iSlotItSync", targets: ["iSlotItSync"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(name: "iSlotItDomain", path: "Packages/iSlotItDomain"),
        .target(
            name: "iSlotItStore",
            dependencies: ["iSlotItDomain", .product(name: "GRDB", package: "GRDB.swift")],
            path: "Packages/iSlotItStore"
        ),
        .target(name: "iSlotItSync", dependencies: ["iSlotItStore"], path: "Packages/iSlotItSync"),
        .target(
            name: "iSlotItPresentation",
            dependencies: ["iSlotItStore", "iSlotItDomain"],
            path: "Apps/iSlotItShared/Presentation"
        ),
        .testTarget(
            name: "iSlotItPresentationTests",
            dependencies: ["iSlotItPresentation", "iSlotItStore", "iSlotItDomain"],
            path: "Packages/iSlotItPresentationTests"
        ),
        .testTarget(
            name: "iSlotItStoreTests",
            dependencies: ["iSlotItStore", "iSlotItDomain", .product(name: "GRDB", package: "GRDB.swift")],
            path: "Packages/iSlotItStoreTests"
        ),
        .testTarget(name: "iSlotItSyncTests", dependencies: ["iSlotItSync", "iSlotItStore"], path: "Packages/iSlotItSyncTests"),
    ]
)
