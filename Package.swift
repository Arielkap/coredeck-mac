// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "CoreDeck",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "CoreDeck"
        ),
        .testTarget(
            name: "CoreDeckTests",
            dependencies: ["CoreDeck"]
        )
    ]
)
