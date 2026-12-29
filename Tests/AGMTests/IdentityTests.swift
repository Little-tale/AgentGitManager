import AGMDomain
import XCTest

@testable import AGMGit
@testable import AGMService

/// 재부팅과 저장소 교체를 구분하고 구버전 등록을 안전하게 전환하는지 확인합니다.
final class IdentityTests: XCTestCase {
  /// 같은 볼륨에서 바뀐 장치 번호만 무시하며 UUID 확인 실패 시 비교를 완화하지 않습니다.
  func testRebootAndVolumeMismatch() throws {
    let volume = UUID()
    let before = RepositoryIdentity(device: "11", inode: "42", volume: volume)
    let after = RepositoryIdentity(device: "12", inode: "42", volume: volume)
    let other = RepositoryIdentity(device: "11", inode: "42", volume: UUID())
    let missing = RepositoryIdentity(device: "11", inode: "42", volume: nil)

    XCTAssertNoThrow(try after.check(before.persistent))
    XCTAssertThrowsError(try other.check(before.persistent, confirmingDevice: true)) {
      XCTAssertEqual($0 as? RepositoryChange, .volumeChanged)
    }

    XCTAssertThrowsError(try missing.check(before.persistent, confirmingDevice: true)) {
      XCTAssertEqual($0 as? RepositoryChange, .volumeUnavailable)
    }
  }

  /// UUID가 없는 환경의 등록은 장치 번호가 달라질 때마다 확인을 요구합니다.
  func testFallback() throws {
    let current = RepositoryIdentity(device: "12", inode: "42", volume: nil)
    XCTAssertEqual(current.persistent, "12:42")
    XCTAssertNoThrow(try current.check("12:42"))
    XCTAssertThrowsError(try current.check("11:42")) {
      XCTAssertEqual($0 as? RepositoryChange, .deviceNumberChanged)
    }

    XCTAssertNoThrow(try current.check("11:42", confirmingDevice: true))
    XCTAssertThrowsError(try current.check("11:43", confirmingDevice: true))
    XCTAssertThrowsError(try current.check("v3:11:42", confirmingDevice: true))
  }

  /// 실제 디스크에서 읽은 구버전 식별자를 갱신해도 정책과 인증 연결은 유지됩니다.
  func testLegacyMigration() throws {
    let f = try Fixture()
    let repo = LocalRepository(f.root.path)
    let identity = try RepositoryIdentity.read(f.root.appendingPathComponent(".git"))
    var original = f.project
    original.identity = identity.legacy
    original.pin = "fixture"
    original.accountID = UUID()
    original.hooksEnabled = true
    original.protected = ["stable"]
    original.protectionEnabled = false
    original.setAlias("표시 이름")

    let legacy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(original))
    let candidate = try repo.reviewedProject(legacy)
    var list = [original]
    try Vault.replaceIdentity(in: &list, original: legacy, current: candidate)

    var expected = original
    expected.identity = identity.persistent
    XCTAssertEqual(list, [expected])
    XCTAssertEqual(candidate.id, original.id)
    XCTAssertNoThrow(try repo.validate(candidate))

    list[0].enabled = false
    XCTAssertThrowsError(try Vault.replaceIdentity(in: &list, original: legacy, current: candidate)) {
      XCTAssertEqual($0 as? RepositoryChange, .registrationChanged)
    }

    XCTAssertFalse(list[0].enabled)
  }

  /// 장치 번호만 바뀌면 명시적인 확인을 요구하고 origin이 달라지면 후보도 만들지 않습니다.
  func testLegacyConfirmation() throws {
    let f = try Fixture()
    let repo = LocalRepository(f.root.path)
    let identity = try RepositoryIdentity.read(f.root.appendingPathComponent(".git"))
    var legacy = f.project
    legacy.identity = (identity.device == "1" ? "2:" : "1:") + identity.inode

    XCTAssertThrowsError(try repo.validate(legacy)) {
      XCTAssertEqual($0 as? RepositoryChange, .deviceNumberChanged)
    }

    let confirmed = try repo.reviewedProject(legacy, confirmingDevice: true)
    XCTAssertEqual(confirmed, f.project)
    _ = try f.git.call(["remote", "set-url", "origin", "git@example.invalid:other.git"])

    XCTAssertThrowsError(try repo.reviewedProject(legacy, confirmingDevice: true)) {
      XCTAssertEqual($0 as? RepositoryChange, .originChanged)
    }
  }

  /// 동일 경로와 origin을 가진 새 .git 디렉터리도 재연결 대상으로 허용하지 않습니다.
  func testReplacement() async throws {
    let f = try Fixture()
    let dir = f.root.appendingPathComponent(".git")
    let old = f.root.appendingPathComponent("previous")
    let identity = try RepositoryIdentity.read(dir)
    var legacy = f.project
    legacy.identity = identity.legacy

    try FileManager.default.moveItem(at: dir, to: old)
    try FileManager.default.copyItem(at: old, to: dir)
    let repo = LocalRepository(f.root.path)
    XCTAssertThrowsError(try repo.reviewedProject(legacy, confirmingDevice: true)) {
      XCTAssertEqual($0 as? RepositoryChange, .repositoryReplaced)
    }

    let response = await f.manager().run(f.request(.status))
    XCTAssertEqual(response.code, "changed")
    XCTAssertTrue(response.diagnostic?.contains("repositoryReplaced") == true)
    XCTAssertFalse(response.diagnostic?.contains(f.root.path) == true)
  }
}
