import AGMDomain
import XCTest

@testable import AGMCore
@testable import AGMGit

/// 브랜치 승인과 충돌 처리 정책을 실제 로컬 저장소에서 검증합니다.
final class PolicyTests: XCTestCase {
  /// 승인 모드를 끈 프로젝트만 main 병합을 허용하고 Push 인증은 계속 요구합니다.
  func testProtectionSwitch() async throws {
    for enabled in [false, true] {
      let fixture = try Fixture(protection: enabled)
      let manager = fixture.manager()
      _ = try fixture.git.call(["switch", "-c", "main"])

      let merge = await manager.run(fixture.request(.merge, "feature"))
      XCTAssertEqual(merge.code, enabled ? "approvalDenied" : "ok")

      let push = await manager.run(fixture.request(.push))
      XCTAssertEqual(push.code, enabled ? "approvalDenied" : "keychain")
    }
  }

  /// 미등록 경로와 승인 거부, 승인 중 변경 및 원격 주소 교체를 검사합니다.
  func testPolicy() async throws {
    let f = try Fixture()
    let m = f.manager()
    let unregistered = await m.run(Request(.status, project: "/unknown"))
    XCTAssertEqual(unregistered.code, "unknownProject")
    _ = try f.git.call(["branch", "main"])
    let automatic = await m.run(f.request(.merge, "main"))
    XCTAssertTrue(automatic.success)
    _ = try f.git.call(["switch", "main"])
    let denied = await m.run(f.request(.push))
    XCTAssertEqual(denied.code, "approvalDenied")

    let stale = await f.manager { _, _, _ in
      try? f.commit("changed")

      return true
    }.run(f.request(.push))
    XCTAssertEqual(stale.code, "stale")

    let locked = await m.run(f.request(.fetch))
    XCTAssertEqual(locked.code, "keychain")
    _ = try f.git.call(["remote", "set-url", "origin", "git@example.invalid:other.git"])
    let changed = await m.run(f.request(.status))
    XCTAssertEqual(changed.code, "changed")
    XCTAssertTrue(f.project.protects("release/1.0"))
  }

  /// 병합과 리베이스 각각에서 충돌 해결 후 계속 및 취소를 검증합니다.
  func testConflicts() async throws {
    for action in [Action.merge, .rebase] {
      for end in [Action.abort, .continue] {
        let f = try Fixture()
        let m = f.manager()
        _ = try f.git.call(["switch", "-c", "dev"])
        try f.commit("theirs")
        _ = try f.git.call(["switch", "feature"])
        try f.commit("ours")

        let conflict = await m.run(f.request(action, "dev"))
        XCTAssertEqual(conflict.code, "conflict")
        XCTAssertEqual(conflict.items, ["file"])

        if end == .continue {
          try "resolved".write(
            to: f.root.appendingPathComponent("file"), atomically: true, encoding: .utf8)
          _ = try f.git.call(["add", "file"])
        }

        let resolved = await m.run(f.request(end))
        XCTAssertEqual(resolved.code, "ok")
        XCTAssertNil(f.pending(f.project.id))
      }
    }
  }
}
