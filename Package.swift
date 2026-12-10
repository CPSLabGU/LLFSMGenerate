// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

/// Package definition.
let package = Package(
    name: "LLFSMGenerate",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other
        // packages.
        .executable(
            name: "llfsm-generate",
            targets: ["MachineGenerator"]
        ),
        .library(name: "LLFSMGenerate", targets: ["GeneratorCommands"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-docc-plugin", from: "1.4.2"),
        .package(url: "https://github.com/mipalgu/VHDLMachines", from: "5.0.1"),
        .package(url: "https://github.com/mipalgu/VHDLParsing", from: "2.7.0"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
        .package(url: "https://github.com/mipalgu/VHDLKripkeStructureGenerator.git", from: "0.6.2"),
        .package(url: "https://github.com/CPSLabGU/SwiftUtils.git", from: "1.0.0"),
        .package(url: "https://github.com/CPSLabGU/VHDLJSModels", from: "4.0.0"),
        .package(url: "https://github.com/CPSLabGU/VHDLKripkeStructures", branch: "memory"),
        // .package(url: "https://github.com/CPSLabGU/VHDLKripkeStructures", from: "2.1.0"),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .executableTarget(
            name: "MachineGenerator",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "VHDLMachines", package: "VHDLMachines"),
                .product(name: "VHDLParsing", package: "VHDLParsing"),
                .product(name: "VHDLKripkeStructureGenerator", package: "VHDLKripkeStructureGenerator"),
                .product(name: "SwiftUtils", package: "SwiftUtils"),
                .product(name: "VHDLJSModels", package: "VHDLJSModels"),
                .product(name: "VHDLKripkeStructures", package: "VHDLKripkeStructures"),
                .target(name: "GeneratorCommands"),
            ],
            swiftSettings: [.unsafeFlags(["-parse-as-library"], .when(platforms: [.windows]))],
        ),
        .target(
            name: "GeneratorCommands",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "VHDLMachines", package: "VHDLMachines"),
                .product(name: "VHDLParsing", package: "VHDLParsing"),
                .product(name: "VHDLKripkeStructureGenerator", package: "VHDLKripkeStructureGenerator"),
                .product(name: "SwiftUtils", package: "SwiftUtils"),
                .product(name: "VHDLJSModels", package: "VHDLJSModels"),
                .product(name: "VHDLKripkeStructures", package: "VHDLKripkeStructures"),
            ]
        ),
        .testTarget(
            name: "GeneratorTests",
            dependencies: [
                .target(name: "GeneratorCommands"),
                .product(name: "VHDLMachines", package: "VHDLMachines"),
                .product(name: "VHDLParsing", package: "VHDLParsing"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "VHDLKripkeStructureGenerator", package: "VHDLKripkeStructureGenerator"),
                .product(name: "SwiftUtils", package: "SwiftUtils"),
                .product(name: "VHDLJSModels", package: "VHDLJSModels"),
                .target(name: "TestHelpers"),
                .product(name: "VHDLKripkeStructures", package: "VHDLKripkeStructures"),
            ]
        ),
        .testTarget(
            name: "TestHelpers",
            dependencies: [
                .product(name: "VHDLMachines", package: "VHDLMachines"),
                .product(name: "VHDLParsing", package: "VHDLParsing"),
                .product(name: "VHDLJSModels", package: "VHDLJSModels"),
                .product(name: "VHDLKripkeStructures", package: "VHDLKripkeStructures"),
            ]
        ),
    ]
)
