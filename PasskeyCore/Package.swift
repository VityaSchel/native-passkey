// swift-tools-version: 6.2

import PackageDescription

let package = Package(
	name: "PasskeyCore",
	platforms: [.macOS("15.0")],
	products: [
		.library(name: "PasskeyCore", targets: ["PasskeyCore"]),
	],
	targets: [
		.target(name: "PasskeyCore", swiftSettings: [.treatAllWarnings(as: .error)]),
		.testTarget(name: "PasskeyCoreTests", dependencies: ["PasskeyCore"], resources: [.copy("Corpus")], swiftSettings: [.treatAllWarnings(as: .error)]),
	]
)
