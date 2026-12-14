// swift-tools-version: 6.3

import PackageDescription

let coreVersion = "0.1.0-alpha"
#if os(macOS)
let archive = "OmFileFormatCore.xcframework.zip"
let checksum = "bc41e00e5162972e58c1b5384aba42c77ab934c93f79e51eb98bd5fb6f0d5d91"
#else
let archive = "OmFileFormatCore.artifactbundle.zip"
let checksum = "7683510c2e2c2b1906f80594a4f622fdf3cd16c5ad2457d060d07bdd6e8c7f83"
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
            dependencies: ["OmFileFormat", "OmFileFormatC"],
            // These fixtures require internal C codec symbols outside the OM ABI.
            exclude: [
                "BoundedDecoderTests.swift",
                "CompressedBytesCompatibilityTests.swift",
                "CompressedBytesAdditionalFixtures.swift"
            ]
        ),
    ]
)
