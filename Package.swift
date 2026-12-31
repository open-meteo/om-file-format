// swift-tools-version: 6.3

import PackageDescription

let coreVersion = "0.1.0-alpha.2"
#if os(macOS)
let archive = "OmFileFormatCore.xcframework.zip"
let checksum = "f970fadc462595ca512f9e65384bcaba42847c576818eecde953230e69240934"
#else
let archive = "OmFileFormatCore.artifactbundle.zip"
let checksum = "0e4789dc6a0b8399f57d08c8fb952b3a1164c709a88977e087b624c2c79ff251"
#endif

let package = Package(
    name: "om-file-format",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "OmFileFormat",
            targets: ["OmFileFormat"]),
    ],
    targets: [
        .target(
            name: "OmFileFormat",
            dependencies: ["OmFileFormatC"],
            path: "Swift/OmFileFormat",
            swiftSettings: [
                .unsafeFlags(["-cross-module-optimization", "-Ounchecked"],
                             .when(configuration: .release))
            ]
        ),
        .binaryTarget(
            name: "OmFileFormatC",
            url: "https://github.com/open-meteo/om-file-format-core-rs/releases/download/\(coreVersion)/\(archive)",
            checksum: checksum
        ),
        .testTarget(
            name: "OmFileFormatTests",
            dependencies: ["OmFileFormat", "OmFileFormatC"]
        ),
    ]
)
