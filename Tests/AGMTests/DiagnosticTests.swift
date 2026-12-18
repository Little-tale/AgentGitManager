import AGMDomain
import XCTest

@testable import AGMDesktop
@testable import AGMGit

/// 배포용 로그에 차단 원인은 포함하고 저장소 식별 정보는 제외하는지 확인합니다.
final class DiagnosticTests: XCTestCase {
  /// 설정 이름 안의 인증정보와 설정 값이 응답 및 기록으로 유출되지 않아야 합니다.
  func testConfigurationReport() async throws {
    let f = try Fixture()
    let privateURL = "https://private-token@example.invalid/private"
    _ = try f.git.call(["config", "extensions.worktreeConfig", "true"])
    _ = try f.git.call(["config", "url." + privateURL + ".insteadOf", "hidden-value"])
    _ = try f.git.call(["config", "filter.lfs.clean", "hidden-command"])
    _ = try f.git.call(["config", "--worktree", "include.path", f.root.path + "/missing"])

    let response = await f.manager().run(f.request(.status))
    XCTAssertEqual(response.code, "unsupported")
    let bytes = try JSONEncoder().encode(response)
    let decoded = try JSONDecoder().decode(Response.self, from: bytes)
    let entry = Activity(project: "private-project", action: "status", result: decoded)
    let report = try JSONDecoder().decode(Activity.self, from: JSONEncoder().encode(entry)).report

    for text in ["local", "worktree", "url.*", "filter.lfs.clean", "include.path", "unsupported"] {
      XCTAssertTrue(report.contains(text), text)
    }

    for text in ["private-token", "example.invalid", "hidden-", f.root.path, "private-project"] {
      XCTAssertFalse(report.contains(text))
      XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains(text))
    }
  }

  /// 이전 기록에서 원인을 추측하거나 현재 버전을 과거 기록에 덧붙이지 않습니다.
  func testLegacyHistory() throws {
    let data = Data("""
      {"id":"11223344-5566-7788-9900-112233445566","time":1,"project":"private-project",
       "branch":"private-branch","action":"push","code":"unsupported"}
      """.utf8)
    let entry = try JSONDecoder().decode(Activity.self, from: data)

    XCTAssertNil(entry.diagnostic)
    XCTAssertNil(entry.version)
    XCTAssertTrue(entry.report.contains("push · unsupported"))
    XCTAssertFalse(entry.report.contains("private"))
  }
}
