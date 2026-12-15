import AGMCore
import AGMDomain
import XCTest

/// 기존 등록 데이터와 앱 표시 이름, GitHub 인증 방식의 호환성을 검증합니다.
final class ProjectTests: XCTestCase {
  /// 이전 버전의 키체인 데이터를 읽고 별칭 저장 및 초기화 후 등록 상태를 대조합니다.
  func testAliasRoundTrip() throws {
    let legacy = Data(
      """
      {
        "id": "11223344-5566-7788-9900-112233445566",
        "path": "/tmp/original",
        "identity": "1:2",
        "remote": {"url":"user@example.com:repo.git", "account":"user@example.com:22"},
        "pin": "host",
        "enabled": false,
        "protected": ["main","release/*"]
      }
      """.utf8)
    let original = try JSONDecoder().decode(Project.self, from: legacy)
    var edited = original
    XCTAssertEqual(original.displayName, "original")
    XCTAssertNil(original.agentFingerprint)
    XCTAssertTrue(original.protects("main"))
    XCTAssertTrue(original.protects("release/1"))

    edited.setAlias("  개인 프로젝트  ")
    let data = try JSONEncoder().encode(edited)
    var saved = try JSONDecoder().decode(Project.self, from: data)
    XCTAssertEqual(saved.displayName, "개인 프로젝트")
    XCTAssertEqual(saved.name, "original")

    saved.setAlias("  \n ")
    XCTAssertEqual(saved, original)
  }

  /// 승인 모드를 저장하고 복원해도 사용자 규칙과 원격 대조 대상은 유지됩니다.
  func testProtectionRoundTrip() throws {
    let remote = try Remote("git@github.com:owner/repo.git")
    var project = Project(path: "/repo", identity: "1", remote: remote)
    XCTAssertTrue(project.protects("main"))

    project.protected = ["stable", "release/*"]
    project.protectionEnabled = false
    let data = try JSONEncoder().encode(project)
    var saved = try JSONDecoder().decode(Project.self, from: data)

    XCTAssertFalse(saved.protects("stable"))
    XCTAssertFalse(saved.protects("release/2"))
    XCTAssertTrue(saved.matchesRule("release/2"))
    XCTAssertTrue(saved.enabled)

    saved.protectionEnabled = true
    XCTAssertEqual(saved.protected, project.protected)
    XCTAssertTrue(saved.protects("stable"))
    XCTAssertTrue(saved.protects("release/2"))
    XCTAssertFalse(saved.protects("main"))

    saved.protected = []
    XCTAssertFalse(saved.protectionEnabled)

    saved.protectionEnabled = true
    XCTAssertTrue(saved.protects("main"))
  }

  /// 같은 별칭이나 다른 프로젝트의 UUID를 별칭으로 지정해도 실제 선택자는 유지됩니다.
  func testSelection() throws {
    let remote = try Remote("git@github.com:owner/repo.git")
    var first = Project(path: "/alpha", identity: "1", remote: remote)
    var second = Project(path: "/alpha/beta", identity: "2", remote: remote)
    first.setAlias("같은 이름")
    second.setAlias("같은 이름")
    let projects = [first, second]

    XCTAssertNil(Manager.resolve("같은 이름", in: projects))
    XCTAssertEqual(Manager.resolve("alpha", in: projects), first)
    XCTAssertEqual(Manager.resolve("/alpha/beta/src", in: projects), second)
    XCTAssertEqual(Manager.resolve(second.id.uuidString, in: projects), second)

    second.setAlias(first.id.uuidString)
    XCTAssertEqual(Manager.resolve(first.id.uuidString, in: [first, second]), first)

    let duplicate = Project(path: "/other/alpha", identity: "3", remote: remote)
    XCTAssertNil(Manager.resolve("alpha", in: [first, duplicate]))
  }

  /// GitHub의 두 주소 형식을 인식하고 같은 계정의 프로젝트도 키를 따로 저장합니다.
  func testGitHubIdentity() throws {
    let scp = try Remote("git@github.com:owner/repo.git")
    let ssh = try Remote("ssh://git@github.com/owner/repo.git")
    XCTAssertTrue(scp.isGitHub)
    XCTAssertTrue(ssh.isGitHub)
    XCTAssertEqual(scp.account, ssh.account)
    XCTAssertFalse(try Remote("git@github.com.example.org:owner/repo.git").isGitHub)
    XCTAssertEqual(try Remote("https://github.com/owner/repo.git").githubHTTPS, scp.githubHTTPS)
    XCTAssertThrowsError(try Remote("user@github.com:owner/repo.git"))

    var a = Project(path: "/a", identity: "1", remote: scp)
    var b = Project(path: "/b", identity: "2", remote: ssh)
    a.agentFingerprint = "SHA256:first"
    b.agentFingerprint = "SHA256:second"
    a.setAlias("개인")
    let data = try JSONEncoder().encode([a, b])

    XCTAssertEqual(try JSONDecoder().decode([Project].self, from: data), [a, b])
  }
}
