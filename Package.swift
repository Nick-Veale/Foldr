// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Foldr",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Foldr", targets: ["Foldr"])],
    dependencies: [.package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.21.0")],
    targets: [
        .target(name: "FoldrCore"),
        .executableTarget(name: "Foldr", dependencies: ["FoldrCore", .product(name: "SwiftTerm", package: "SwiftTerm")]),
        .testTarget(name: "FoldrCoreTests", dependencies: ["FoldrCore"])
    ],
    swiftLanguageModes: [.v5]
)
