// swift-tools-version: 6.2
import CompilerPluginSupport
import PackageDescription

let engine = "Vendor/AeroSpace/Sources/"
let options: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .strictMemorySafety(),
]

let package = Package(
    name: "WorkspaceMenu",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "WorkspaceMenu", targets: ["WorkspaceMenu"]),
        .executable(name: "aerospace", targets: ["Cli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/InerziaSoft/ISSoundAdditions.git", exact: "2.0.1"),
        .package(url: "https://github.com/dduan/TOMLDecoder", exact: "0.4.5"),
        .package(url: "https://github.com/apple/swift-collections.git", exact: "1.6.0",
                 traits: ["UnstableHashedContainers"]),
        .package(url: "https://github.com/soffes/HotKey.git", exact: "0.2.1"),
    ],
    targets: [
        .target(name: "PrivateApi", path: engine + "PrivateApi", publicHeadersPath: "include"),
        .macro(name: "Macros", path: engine + "Macros", swiftSettings: options),
        .target(
            name: "Common",
            dependencies: [.product(name: "OrderedCollections", package: "swift-collections"), "Macros"],
            path: engine + "Common", swiftSettings: options
        ),
        .target(
            name: "AppBundle",
            dependencies: [
                .product(name: "BasicContainers", package: "swift-collections"),
                .product(name: "OrderedCollections", package: "swift-collections"),
                .product(name: "HotKey", package: "HotKey"),
                .product(name: "ISSoundAdditions", package: "ISSoundAdditions"),
                .product(name: "TOMLDecoder", package: "TOMLDecoder"),
                "Common", "Macros", "PrivateApi",
            ],
            path: engine + "AppBundle", swiftSettings: options
        ),
        .executableTarget(
            name: "Cli", dependencies: ["Common", "Macros"],
            path: engine + "Cli", swiftSettings: options
        ),
        .testTarget(
            name: "AppBundleTests", dependencies: ["AppBundle", "Macros"],
            path: engine + "AppBundleTests", swiftSettings: options
        ),
        .target(name: "NotifyCompat", path: "Sources/NotifyCompat"),
        .executableTarget(
            name: "WorkspaceMenu", dependencies: ["AppBundle", "NotifyCompat"],
            path: "WorkspaceMenu", exclude: ["Info.plist", "Notify.h"],
            swiftSettings: [.define("INTEGRATED"), .swiftLanguageMode(.v5)]
        ),
    ]
)
