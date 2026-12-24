// swift-tools-version:5.10
// Bobine — un magnéto à bande qui joue les radios du monde, app macOS native.
import PackageDescription

let package = Package(
    name: "Bobine",
    platforms: [.macOS("12.3")],
    targets: [.executableTarget(name: "Bobine", path: "Sources/Bobine")]
)
