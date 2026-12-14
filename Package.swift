// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "Parallax", platforms: [.macOS(.v14), .iOS(.v17)],
  products: [.library(name: "Parallax", targets: ["Parallax"])],
  targets: [
    .target(name: "DepthPacking"),
    .target(name: "Parallax", dependencies: ["DepthPacking"], resources: [.copy("Shaders")]),
    .testTarget(name: "ParallaxTests", dependencies: ["Parallax"]),
  ])
