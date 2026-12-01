// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "LiveVoicePolicy", platforms: [.macOS(.v13), .iOS(.v15)], targets: [
  .target(name: "LiveVoicePolicy", path: "ios", exclude: ["PentacleLiveVoiceModule.swift", "LiveVoiceSession.swift", "LiveVoiceCredentials.swift", "PentacleCarPlaySceneDelegate.swift", "PentacleLiveVoice.podspec"], sources: ["LiveVoicePolicy.swift"]),
  .testTarget(name: "LiveVoicePolicyTests", dependencies: ["LiveVoicePolicy"], path: "tests", exclude: ["HTTPBoundaryHarness.swift"])
])
