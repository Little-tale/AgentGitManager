import AGMDomain
import XCTest

@testable import AGMGit

/// 사용자 동의와 실제 Git 훅의 실행 순서 및 전송 중단을 검증합니다.
final class HookTests: XCTestCase {
  /// 테스트용 실행 파일을 저장소 안에 만듭니다.
  private func install(_ file: URL, _ script: String) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try ("#!/bin/sh\n" + script + "\n").write(to: file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
  }

  /// 기본 경로와 작업 트리별 Husky 경로에서 허용한 병합만 훅을 호출합니다.
  func testMergeHooks() throws {
    for enabled in [false, true] {
      for path in [".git/hooks", ".husky/_"] {
        let f = try Fixture()
        let marker = f.root.appendingPathComponent(".git/merged")
        var project = f.project
        XCTAssertFalse(project.hooksEnabled)
        project.hooksEnabled = enabled

        let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        let repo = LocalRepository(saved.path, hooksEnabled: saved.hooksEnabled)
        _ = try f.git.call(["switch", "-c", "source"])
        try f.commit("next")
        _ = try f.git.call(["switch", "feature"])

        if path != ".git/hooks" {
          try ".husky/_/\n".write(
            to: f.root.appendingPathComponent(".git/info/exclude"), atomically: true, encoding: .utf8)
          _ = try f.git.call(["config", "extensions.worktreeConfig", "true"])
          _ = try f.git.call(["config", "--worktree", "core.hooksPath", path])
        }

        try install(f.root.appendingPathComponent(path + "/post-merge"), "touch .git/merged")
        try repo.validate(saved)
        let request = f.request(.merge, "source")
        _ = try repo.perform(request, repo.snapshot(request))

        XCTAssertEqual(FileManager.default.fileExists(atPath: marker.path), enabled)
      }
    }
  }

  /// 서버가 보고한 이전 SHA를 검사하고 실패하거나 HEAD를 바꾼 훅은 전송을 차단합니다.
  func testPushHook() throws {
    guard let port = ProcessInfo.processInfo.environment["AGM_FIXTURE_PORT"] else {
      throw XCTSkip("Use Tests/Fixtures/ssh.py")
    }

    let f = try Fixture("ssh://fixture@127.0.0.1:\(port)/repo.git")
    let transport = SSHTransport()
    let repo = LocalRepository(f.root.path)
    var project = f.project
    project.pin = try transport.fingerprint(project)
    project.hooksEnabled = true
    _ = try f.git.call(["switch", "-c", "hooks"])
    _ = try f.git.call(["config", "core.hooksPath", ".husky/_"])

    let hook = f.root.appendingPathComponent(".husky/_/pre-push")
    let record = f.root.appendingPathComponent(".git/record")
    let script = """
      test -z "$SSH_AUTH_SOCK" || exit 1
      echo "$1 $2" > .git/record
      cat >> .git/record
      """
    try install(hook, script)
    let first = try repo.snapshot(f.request(.push))
    try transport.push(project, password: "test-only", head: first, lease: nil)

    let ref = "refs/heads/hooks"
    let prefix = "origin " + project.remote.url + "\n" + ref + " "
    XCTAssertEqual(try String(contentsOf: record, encoding: .utf8),
      prefix + first.sha + " " + ref + " " + String(repeating: "0", count: 40) + "\n")

    try f.commit("next")
    let next = try repo.snapshot(f.request(.push))
    XCTAssertNil(next.target)
    try install(hook, script + "\nexit 1")
    XCTAssertThrowsError(try transport.push(project, password: "test-only", head: next, lease: nil)) {
      XCTAssertEqual($0 as? Failure, .prePushFailed)
    }

    XCTAssertEqual(try String(contentsOf: record, encoding: .utf8),
      prefix + next.sha + " " + ref + " " + first.sha + "\n")

    try install(hook, "git switch -c changed")
    XCTAssertThrowsError(try transport.push(project, password: "test-only", head: next, lease: nil)) {
      XCTAssertEqual($0 as? Failure, .changed)
    }

    try transport.fetch(project, password: "test-only")
    XCTAssertEqual(try repo.oid("refs/remotes/origin/hooks"), first.sha)
  }
}
