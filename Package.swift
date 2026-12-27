// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ChikiBam",
    platforms: [
        .macOS("14.2")
    ],
    products: [
        .executable(name: "ChikiBam", targets: ["ChikiBam"]),
        .library(name: "ChikiBamCore", targets: ["ChikiBamCore"])
    ],
    targets: [
        .target(name: "ChikiBamCore"),
        .executableTarget(
            name: "ChikiBam",
            dependencies: ["ChikiBamCore"]
        ),
        .testTarget(
            name: "ChikiBamCoreTests",
            dependencies: ["ChikiBamCore"]
        )
    ]
)
