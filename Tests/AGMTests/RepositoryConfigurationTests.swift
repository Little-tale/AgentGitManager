import AGMDomain
import XCTest

@testable import AGMGit

/// 루트 저장소에서 작업 트리 설정의 허용 범위와 재검증을 확인합니다.
final class RepositoryConfigurationTests: XCTestCase {
  /// 확장만 활성화했거나 별도 설정에 일반 옵션만 있으면 등록할 수 있습니다.
  func testWorktreeConfiguration() throws {
    let fixture = try Fixture()
    let repo = LocalRepository(fixture.root.path)

    _ = try fixture.git.call(["config", "--local", "extensions.worktreeConfig", "true"])

    XCTAssertNoThrow(try repo.validate(fixture.project))

    _ = try fixture.git.call(["config", "--worktree", "core.sparseCheckout", "false"])

    XCTAssertNoThrow(try repo.validate(fixture.project))
  }

  /// 등록 후 작업 트리에서 원격 주소나 실행 설정을 바꾸면 다음 요청을 차단합니다.
  func testWorktreeOverrides() throws {
    for key in ["remote.origin.url", "include.path", "core.sshCommand"] {
      let fixture = try Fixture()
      let repo = LocalRepository(fixture.root.path)

      _ = try fixture.git.call(["config", "--local", "extensions.worktreeConfig", "true"])
      _ = try fixture.git.call(["config", "--worktree", key, "/dev/null"])

      XCTAssertThrowsError(try repo.validate(fixture.project)) { error in
        let explanation = (error as? UnsupportedIssue)?.explanation ?? ""
        XCTAssertTrue(explanation.contains("worktree"))
        XCTAssertTrue(explanation.contains(key.lowercased()))
      }
    }
  }

  /// 이름이 비슷해도 명시적으로 지원하지 않는 확장은 허용하지 않습니다.
  func testOtherExtension() throws {
    let fixture = try Fixture()
    let repo = LocalRepository(fixture.root.path)

    _ = try fixture.git.call(["config", "--local", "extensions.worktreeConfigExtra", "true"])

    XCTAssertThrowsError(try repo.inspect()) { error in
      let explanation = (error as? UnsupportedIssue)?.explanation ?? ""
      XCTAssertTrue(explanation.contains("extensions.*"))
    }
  }
}
