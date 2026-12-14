// swift-tools-version: 6.0
import Foundation
import PackageDescription

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let package = Package(
  name: "AgentGitManager", platforms: [.macOS(.v14)],
  products: [
    .library(name: "AGMDesktop", targets: ["AGMDesktop"]),
    .library(name: "AGMClient", targets: ["AGMWire", "AGMDomain"]),
    .executable(name: "agm", targets: ["AGMCLI"]),
    .executable(name: "agm-mcp", targets: ["AGMMCP"]),
  ],
  targets: [
    .target(name: "AGMDomain"),
    .target(name: "AGMCore", dependencies: ["AGMDomain"]),
    .target(
      name: "CSSH", cSettings: [.unsafeFlags(["-I", root + "/.deps/include"])],
      linkerSettings: [
        .unsafeFlags(["-L", root + "/.deps/lib"]), .linkedLibrary("agmtransport"),
        .linkedLibrary("z"), .linkedLibrary("iconv"), .linkedFramework("Security"),
        .linkedFramework("CoreFoundation"),
      ]),
    .target(name: "AGMGit", dependencies: ["AGMCore", "AGMDomain", "CSSH"]),
    .target(name: "AGMWire", dependencies: ["AGMDomain"]),
    .target(name: "AGMService", dependencies: ["AGMCore", "AGMDomain", "AGMWire", "AGMGit"]),
    .target(
      name: "AGMDesktop", dependencies: ["AGMService", "AGMDomain", "AGMCore", "AGMWire", "AGMGit"]),
    .executableTarget(name: "AGMCLI", dependencies: ["AGMWire", "AGMDomain"]),
    .executableTarget(name: "AGMMCP", dependencies: ["AGMWire", "AGMDomain"]),
    .testTarget(
      name: "AGMTests", dependencies: ["AGMDesktop", "AGMGit", "AGMCore", "AGMDomain", "AGMService", "AGMWire"]),
  ])
