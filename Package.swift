// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Clack",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Clack", targets: ["Tacto"])],
    targets: [
        .executableTarget(name: "Tacto", resources: [.copy("Recordings")]),
        .testTarget(name: "TactoTests", dependencies: ["Tacto"]),
    ]
)
