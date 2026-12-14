import XCTest

@testable import AGMDesktop

/// 최신 정식 버전과 호환되는 배포 이미지가 모두 있을 때만 메뉴에 알림을 표시합니다.
final class ReleaseCheckTests: XCTestCase {
  /// 숫자 순서와 아키텍처, 사전 배포, 미완성 및 개발용 파일을 구분합니다.
  func testPublishedVersion() throws {
    let data = Data(
      """
      {
        "tag_name": "v0.10.0",
        "draft": false,
        "prerelease": false,
        "assets": [{"name":"AgentGitManager-0.10.0-arm64.dmg"}]
      }
      """.utf8)
    let release = try JSONDecoder().decode(ReleaseCheck.self, from: data)

    XCTAssertEqual(release.update(from: "0.9.0", architecture: "arm64"), "0.10.0")
    XCTAssertNil(release.update(from: "0.10.0", architecture: "arm64"))
    XCTAssertNil(release.update(from: "1.0.0", architecture: "arm64"))
    XCTAssertNil(release.update(from: "0.1.0", architecture: "x86_64"))

    for candidate in [
      ReleaseCheck(tag_name: "v0.10.0", draft: true, prerelease: false, assets: release.assets),
      ReleaseCheck(tag_name: "v0.10.0", draft: false, prerelease: true, assets: release.assets),
      ReleaseCheck(
        tag_name: "v0.10.0", draft: false, prerelease: false,
        assets: [.init(name: "AgentGitManager-0.10.0-arm64-local.dmg")]),
      ReleaseCheck(
        tag_name: "v0.10.0", draft: false, prerelease: false,
        assets: [.init(name: "AgentGitManager-0.10.0-arm64-pre-notarization.dmg")]),
    ] {
      XCTAssertNil(candidate.update(from: "0.9.0", architecture: "arm64"))
    }
  }
}
