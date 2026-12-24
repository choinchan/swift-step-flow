// swift-tools-version:5.9
import PackageDescription

var products: [Product] = [
    .library(name: "StepFlow", targets: ["StepFlow"]),
]

var targets: [Target] = [
    .target(name: "StepFlow"),
    .testTarget(name: "StepFlowTests", dependencies: ["StepFlow"]),
]

// SwiftUI 가 없는 리눅스에서는 화면 타깃을 뺀다
#if !os(Linux)
products.append(.library(name: "StepFlowUI", targets: ["StepFlowUI"]))
targets.append(.target(name: "StepFlowUI", dependencies: ["StepFlow"]))
targets.append(.testTarget(name: "StepFlowUITests", dependencies: ["StepFlowUI"]))
#endif

let package = Package(
    name: "swift-step-flow",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: products,
    targets: targets
)
