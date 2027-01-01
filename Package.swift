// swift-tools-version: 6.0
import PackageDescription
import Foundation

let steam = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("ios/build/rust/aarch64-apple-ios/release").path

let package = Package(
    name: "Mahoyo",
    platforms: [.iOS(.v17)],
    products: [.library(name: "Mahoyo", targets: ["Mahoyo"])],
    targets: [
        .target(name: "MahoyoRuntime", path: "runtime",
                exclude: ["CMakeLists.txt", "vm/CMakeLists.txt", "choice_runtime.inc",
                          "extra_frontends.inc", "history_rewind.inc", "input_runtime.inc", "steam_checkpoint.inc"],
                publicHeadersPath: ".",
                cxxSettings: [.headerSearchPath("vm"), .unsafeFlags(["-ffp-contract=off"])]),
        .target(name: "Engine", dependencies: ["MahoyoRuntime"], path: "ios/Sources/Engine",
                cxxSettings: [.unsafeFlags(["-ffp-contract=off"])],
                linkerSettings: [.linkedLibrary("c++")]),
        .target(name: "Mahoyo", dependencies: ["Engine"], path: "ios/Sources/Mahoyo", linkerSettings: [
            .unsafeFlags(["-L", steam]), .linkedLibrary("mahoyo_steam"),
            .linkedFramework("Security"), .linkedFramework("SystemConfiguration")
        ])
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
