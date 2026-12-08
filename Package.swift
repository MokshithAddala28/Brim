// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Brim",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Brim",
            path: "Sources/Brim",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("ServiceManagement")]
        )
    ]
)
