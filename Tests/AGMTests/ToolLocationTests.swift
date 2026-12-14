import XCTest

@testable import AGMDesktop

/// 설치 위치와 사용자 홈이 달라도 현재 앱에 맞는 도구 경로를 선택하는지 확인합니다.
final class ToolLocationTests: XCTestCase {
  /// 기존 설치는 사용자별 홈을 사용하고 DMG 앱은 번들 안의 도구를 우선합니다.
  func testIndependentHomes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let bundle = root.appendingPathComponent("Applications/AgentGitManager.app")
    let helpers = bundle.appendingPathComponent("Contents/Helpers")
    let homes = ["first", "second user"].map { root.appendingPathComponent($0) }

    for home in homes {
      let directory = ToolLocation.release(bundle: bundle, home: home)
      XCTAssertEqual(
        directory.path, home.appendingPathComponent("Applications/AgentGitManagerTools").path)
    }

    try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)

    defer { try? FileManager.default.removeItem(at: root) }

    for home in homes {
      XCTAssertEqual(ToolLocation.release(bundle: bundle, home: home).path, helpers.path)
    }
  }
}
