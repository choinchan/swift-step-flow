// swift-tools-version:5.9
import PackageDescription

var products: [Product] = [
    .library(name: "StepFlow", targets: ["StepFlow"]),
]

var targets: [Target] = [
    .target(name: "StepFlow"),
    .testTarget(name: "StepFlowTests", dependencies: ["StepFlow"]),
]

let package = Package(
    name: "swift-step-flow",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: products,
    targets: targets
)
