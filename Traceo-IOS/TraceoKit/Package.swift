// swift-tools-version: 6.2
import PackageDescription

// Logique de Traceo sans interface : testée seule, sur Mac, avec « swift test ».
let package = Package(
    name: "TraceoKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "TraceoKit", targets: ["TraceoKit"])],
    targets: [
        .target(name: "TraceoKit"),
        .testTarget(name: "TraceoKitTests", dependencies: ["TraceoKit"], resources: [.copy("Fixtures")]),
    ]
)
