// swift-tools-version: 6.3

import PackageDescription

let coreVersion = "0.1.0-alpha.1"
#if os(macOS)
let archive = "OmFileFormatCore.xcframework.zip"
let checksum = "095f51b179077eb0a9259fb86f4629cebf7f847745599bcc6b2c0664ba8a629c"
#else
let archive = "OmFileFormatCore.artifactbundle.zip"
let checksum = "17ec363303f123fb684336f0195ee40770b2a6f0949d7a26f985bbc08a069399"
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
