// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RevenuecatPurchasesCapacitor",
    platforms: [.iOS(.v16)],
    products: [
        .library(
            name: "RevenuecatPurchasesCapacitor",
            targets: ["RevenuecatPurchasesCapacitor"])
    ],
    dependencies: [
        .package(name: "capacitor-ios", path: "../capacitor-ios"),
        .package(url: "https://github.com/RevenueCat/purchases-hybrid-common.git", exact: "22.2.1")
    ],
    targets: [
        .target(
            name: "RevenuecatPurchasesCapacitor",
            dependencies: [
                .product(name: "Capacitor", package: "capacitor-ios"),
                .product(name: "PurchasesHybridCommon", package: "purchases-hybrid-common")
            ],
            path: "ios/Sources/RevenuecatPurchasesCapacitor")
    ]
)

// Only Capacitor 8's prebuilt framework needs Cordova. Capacitor 9's `cap sync` replaces the remote
// capacitor-swift-pm dependency with a path to the app's own Capacitor, which builds without it.
let dependsOnPrebuiltCapacitor = package.dependencies.contains { dependency in
    if case .sourceControl(_, let location, _) = dependency.kind {
        return location.contains("capacitor-swift-pm")
    }
    return false
}
if dependsOnPrebuiltCapacitor {
    package.targets.first { $0.name == "RevenuecatPurchasesCapacitor" }?
        .dependencies.append(.product(name: "Cordova", package: "capacitor-ios"))
}
