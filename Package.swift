// swift-tools-version: 6.0
import PackageDescription
import Foundation

// 部分独立安装的 Command Line Tools 没有将 TestingMacros 加入默认插件路径。
let testSettings: [SwiftSetting] = {
    let clt = "/Library/Developer/CommandLineTools"
    let plugins = "\(clt)/usr/lib/swift/host/plugins/testing"
    guard ProcessInfo.processInfo.environment["SDKROOT"]?.hasPrefix("\(clt)/SDKs/") == true,
          FileManager.default.fileExists(atPath: "\(plugins)/libTestingMacros.dylib") else { return [] }
    return [.unsafeFlags(["-plugin-path", plugins])]
}()

let package = Package(
    name: "Pulse",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Pulse",
            path: "Sources/Pulse"
        ),
        .testTarget(name: "PulseTests", dependencies: ["Pulse"], swiftSettings: testSettings)
    ],
    swiftLanguageModes: [.v5]
)
