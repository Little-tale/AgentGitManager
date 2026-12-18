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

  /// 감시 설정을 보존하고 훅을 허용한 Git 명령에서도 외부 감시기를 실행하지 않습니다.
  func testFSMonitorOverride() throws {
    let fixture = try Fixture()
    let repo = LocalRepository(fixture.root.path)
    let script = fixture.root.appendingPathComponent(".git/monitor")
    let marker = fixture.root.appendingPathComponent(".git/monitor-ran")

    try "#!/bin/sh\ntouch .git/monitor-ran\n".write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    _ = try fixture.git.call(["config", "--local", "core.fsmonitor", "true"])
    _ = try repo.inspect()

    _ = try fixture.git.call(["config", "--local", "extensions.worktreeConfig", "true"])
    _ = try fixture.git.call(["config", "--worktree", "core.fsmonitor", script.path])
    try repo.validate(fixture.project)

    XCTAssertEqual(try fixture.git.call(["config", "--get", "core.fsmonitor"]), "false")
    _ = try fixture.git.call(["status", "--porcelain"], hooks: true)
    XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    XCTAssertEqual(try fixture.git.call(["config", "--worktree", "--get", "core.fsmonitor"]), script.path)
    XCTAssertEqual(try fixture.git.call(["config", "--local", "--get", "core.fsmonitor"]), "true")

    _ = try fixture.git.call(["config", "--local", "core.fsmonitorExtra", "true"])
    XCTAssertThrowsError(try repo.validate(fixture.project))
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
