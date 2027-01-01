// swift-tools-version: 6.2
import CompilerPluginSupport
import PackageDescription

let engine = "Vendor/AeroSpace/Sources/"
let defi = "Vendor/Defi/"
let options: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .strictMemorySafety(),
]

let package = Package(
    name: "WorkspaceMenu",
    platforms: [.macOS("15.4")],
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
                "Common", "DefiMacOS", "Macros", "PrivateApi", "Strip",
            ],
            path: engine + "AppBundle", swiftSettings: options
        ),
        .executableTarget(
            name: "Cli", dependencies: ["Common", "Macros"],
            path: engine + "Cli", swiftSettings: options
        ),
        .testTarget(
            name: "AppBundleTests", dependencies: ["AppBundle", "Macros"],
            path: engine + "AppBundleTests", swiftSettings: options,
            // The simulated Mac has an executor of its own, and with that the tests ask for a function that only macOS 26 has. Built with
            // Xcode 26 they didn't load on macOS 15. A weak library leaves out what isn't there. The app has no such executor.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-weak-lswift_Concurrency"])]
        ),
        .executableTarget(
            name: "WorkspaceMenu", dependencies: ["AppBundle", "Common"],
            path: "WorkspaceMenu", exclude: ["Info.plist", "default-config.toml"],
            swiftSettings: [.define("INTEGRATED"), .swiftLanguageMode(.v5)]
        ),

        // Defi's files (Vendor/Defi/UPSTREAM.md) are built as Defi builds them, without `options`.
        .target(name: "DefiModel", path: defi + "Sources/DefiModel"),
        .target(name: "DefiCore", dependencies: ["DefiModel"], path: defi + "Sources/DefiCore"),
        .target(name: "DefiConfig", path: defi + "Sources/DefiConfig"),
        .target(name: "DefiMacOS", dependencies: ["DefiConfig", "DefiCore", "DefiModel"], path: defi + "Sources/DefiMacOS"),
        .testTarget(name: "DefiModelTests", dependencies: ["DefiModel"], path: defi + "Tests/DefiModelTests"),
        .testTarget(name: "DefiCoreTests", dependencies: ["DefiCore", "DefiModel"], path: defi + "Tests/DefiCoreTests"),
        .testTarget(
            name: "DefiMacOSTests", dependencies: ["DefiConfig", "DefiCore", "DefiMacOS", "DefiModel"],
            path: defi + "Tests/DefiMacOSTests"
        ),
        // Our own door to Defi's motion.
        .testTarget(
            name: "MotionHostTests", dependencies: ["DefiMacOS", "DefiModel"], path: defi + "Tests/WorkspaceMenu"
        ),

        // Our strip logic on top of Defi's column maths (3.0), for scrolling workspaces.
        .target(name: "Strip", dependencies: ["DefiCore", "DefiModel"], path: "Sources/Strip", swiftSettings: options),
        .testTarget(name: "StripTests", dependencies: ["Strip"], path: "tests/StripTests", swiftSettings: options),
    ]
)
