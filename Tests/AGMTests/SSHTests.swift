import AGMDomain
import XCTest

@testable import AGMGit

/// 루프백 SSH 서버에서 인증과 원격 참조 갱신을 검증합니다.
final class SSHTests: XCTestCase {
  /// 지문과 비밀번호 오류, Push와 Pull, lease 조건을 검사하며 서버가 없으면 건너뜁니다.
  func testSSH() throws {
    guard let port = ProcessInfo.processInfo.environment["AGM_FIXTURE_PORT"], UInt16(port) != nil
    else {
      throw XCTSkip("Use Tests/Fixtures/ssh.py")
    }

    let f = try Fixture("ssh://fixture@127.0.0.1:\(port)/repo.git")
    let t = SSHTransport()
    let repo = LocalRepository(f.root.path)
    var p = f.project
    let password = "test-only"
    p.pin = try t.fingerprint(p)
    XCTAssertEqual(p.pin.count, 64)

    var wrong = p
    wrong.pin = "bad"
    XCTAssertThrowsError(try t.check(wrong, password: password)) {
      XCTAssertEqual($0 as? Failure, .hostMismatch)
    }

    XCTAssertThrowsError(try t.check(p, password: "wrong")) {
      XCTAssertEqual($0 as? Failure, .authentication)
    }

    try t.check(p, password: password)

    let head = try repo.snapshot(f.request(.push))
    try t.push(p, password: password, head: head, lease: nil)

    var push = f.request(.push)
    push.upstream = true
    _ = try repo.perform(push, head)
    XCTAssertEqual(try f.git.call(["rev-parse", "--abbrev-ref", "@{upstream}"]), "origin/feature")
    try t.fetch(p, password: password)
    XCTAssertEqual(try repo.snapshot(f.request(.pull)).target, head.sha)
    try f.commit("next")

    let next = try repo.snapshot(f.request(.push))
    XCTAssertThrowsError(try t.push(p, password: password, head: next, lease: next.sha)) {
      XCTAssertEqual($0 as? Failure, .stale)
    }

    try t.push(p, password: password, head: next, lease: head.sha)
    XCTAssertThrowsError(try t.push(p, password: password, head: head, lease: nil))
    _ = try f.git.call(["switch", "-c", "old", head.sha])
    _ = try f.git.call(["branch", "-f", "feature", head.sha])
    _ = try f.git.call(["switch", "feature"])
    try t.fetch(p, password: password)

    let pull = f.request(.pull)
    _ = try repo.perform(pull, repo.snapshot(pull))
    XCTAssertEqual(try repo.snapshot(pull).sha, next.sha)
    try t.push(p, password: password, head: head, lease: next.sha)
    try t.fetch(p, password: password)
    XCTAssertEqual(try repo.snapshot(pull).target, head.sha)
  }

  /// 여러 키가 등록되어 있어도 선택한 키로만 인증하고 원격 작업을 수행합니다.
  func testSelectedAgentKey() throws {
    let env = ProcessInfo.processInfo.environment

    guard let port = env["AGM_FIXTURE_PORT"], UInt16(port) != nil,
      let rejected = env["AGM_KEY_rejected"], let selected = env["AGM_KEY_ed25519"]
    else {
      throw XCTSkip("Use Tests/Fixtures/ssh.py")
    }

    let f = try Fixture("ssh://git@127.0.0.1:\(port)/repo.git")
    let transport = SSHTransport()
    let repo = LocalRepository(f.root.path)
    var p = f.project
    p.pin = try transport.fingerprint(p)
    let fingerprints = try AgentKey.available().map(\.fingerprint)
    XCTAssertTrue(fingerprints.contains(selected))
    XCTAssertTrue(fingerprints.contains(rejected))

    for key in [rejected, "missing"] {
      p.agentFingerprint = key
      XCTAssertThrowsError(try transport.check(p, password: nil)) {
        XCTAssertEqual($0 as? Failure, .authentication)
      }
    }

    for name in ["rsa", "ecdsa", "ed25519"] {
      p.agentFingerprint = try XCTUnwrap(env["AGM_KEY_" + name])
      XCTAssertNoThrow(try transport.check(p, password: nil), name)
    }

    var wrong = p
    wrong.pin = "bad"
    XCTAssertThrowsError(try transport.check(wrong, password: nil)) {
      XCTAssertEqual($0 as? Failure, .hostMismatch)
    }

    _ = try f.git.call(["switch", "-c", "agent"])
    let head = try repo.snapshot(f.request(.push))
    try transport.push(p, password: nil, head: head, lease: nil)
    var push = f.request(.push)
    push.upstream = true
    _ = try repo.perform(push, head)
    XCTAssertEqual(try f.git.call(["rev-parse", "--abbrev-ref", "@{upstream}"]), "origin/agent")
    try transport.fetch(p, password: nil)
    XCTAssertEqual(try repo.snapshot(f.request(.pull)).target, head.sha)
    try f.commit("agent next")

    let next = try repo.snapshot(f.request(.push))
    XCTAssertThrowsError(try transport.push(p, password: nil, head: next, lease: next.sha)) {
      XCTAssertEqual($0 as? Failure, .stale)
    }

    try transport.push(p, password: nil, head: next, lease: head.sha)
    _ = try f.git.call(["reset", "--hard", head.sha])
    try transport.fetch(p, password: nil)

    let pull = f.request(.pull)
    _ = try repo.perform(pull, repo.snapshot(pull))
    XCTAssertEqual(try repo.snapshot(pull).sha, next.sha)
  }
}
