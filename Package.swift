// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "larkdraw",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "EditorCore", targets: ["EditorCore"]),
        .library(name: "EditorCommands", targets: ["EditorCommands"]),
        .library(name: "EditorInteraction", targets: ["EditorInteraction"]),
        .library(name: "MetalCanvas", targets: ["MetalCanvas"]),
        .library(name: "DocumentIO", targets: ["DocumentIO"]),
        .library(name: "ImportExport", targets: ["ImportExport"]),
        .library(name: "ComponentLibrary", targets: ["ComponentLibrary"]),
        .library(name: "EditorUI", targets: ["EditorUI"]),
        .executable(name: "VisualEditorMac", targets: ["VisualEditorMac"])
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")
    ],
    targets: [
        .target(name: "EditorCore"),
        .target(name: "EditorCommands", dependencies: ["EditorCore"]),
        .target(name: "EditorInteraction", dependencies: ["EditorCore", "EditorCommands", "ComponentLibrary"]),
        .target(
            name: "MetalCanvas",
            dependencies: ["EditorCore", "EditorCommands", "EditorInteraction", "ComponentLibrary"],
            resources: [
                .process("Resources")
            ]
        ),
        .target(name: "DocumentIO", dependencies: ["EditorCore"]),
        .target(name: "ImportExport", dependencies: ["EditorCore", "ComponentLibrary", .product(name: "ZIPFoundation", package: "ZIPFoundation")]),
        .target(name: "ComponentLibrary", dependencies: ["EditorCore"]),
        .target(
            name: "EditorUI",
            dependencies: ["EditorCore", "EditorInteraction", "ComponentLibrary"],
            resources: [
                .process("Resources")
            ]
        ),
        .executableTarget(
            name: "VisualEditorMac",
            dependencies: [
                "EditorCore",
                "EditorCommands",
                "EditorInteraction",
                "MetalCanvas",
                "DocumentIO",
                "ImportExport",
                "ComponentLibrary",
                "EditorUI"
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("MetalKit")
            ]
        ),
        .testTarget(name: "EditorCoreTests", dependencies: ["EditorCore"]),
        .testTarget(name: "EditorCommandsTests", dependencies: ["EditorCommands", "EditorCore"]),
        .testTarget(name: "EditorInteractionTests", dependencies: ["EditorInteraction", "EditorCommands", "EditorCore"]),
        .testTarget(name: "DocumentIOTests", dependencies: ["DocumentIO", "EditorCore"]),
        .testTarget(name: "ImportExportTests", dependencies: ["ImportExport", "ComponentLibrary", "EditorCore", "DocumentIO", "MetalCanvas", .product(name: "ZIPFoundation", package: "ZIPFoundation")])
    ]
)
