import AGMDomain
import XCTest

@testable import AGMService

/// 사용자 키체인 없이 계정 저장과 원격 주소별 인증 범위를 검사합니다.
final class AccountTests: XCTestCase {
  /// 기본 계정을 교체해도 기존 프로젝트는 연결된 인증정보만 사용할 수 있습니다.
  func testBindings() throws {
    var records = AccountStore()
    let first = Account(method: .token, login: "sample", githubID: 1)
    let other = Account(method: .oauth, login: "second", githubID: 2)
    try records.save(first, secret: "fixture-one")
    try records.save(other, secret: "fixture-two")
    XCTAssertEqual(records.accounts.filter(\.isDefault).map(\.id), [first.id])

    var project = Project(
      path: "/example", identity: "1", remote: try Remote("git@github.com:a/b.git"))
    project.accountID = first.id
    records.makeDefault(other)
    let data = try JSONEncoder().encode(records)
    let restored = try JSONDecoder().decode(AccountStore.self, from: data)
    XCTAssertEqual(restored.accounts.filter(\.isDefault).map(\.id), [other.id])
    XCTAssertEqual(try restored.credential(project), "fixture-one")
    XCTAssertThrowsError(try records.delete(first.id, projects: [project]))
    XCTAssertFalse(
      String(decoding: try JSONEncoder().encode(project), as: UTF8.self).contains("fixture-one"))

    try records.delete(other.id, projects: [project])
    XCTAssertTrue(records.accounts[0].isDefault)
    XCTAssertNil(records.secrets[other.id])
  }

  /// 재인증에서 사용자 교체와 중복 등록을 막고 같은 사용자의 토큰 갱신을 허용합니다.
  func testReplaceIdentity() throws {
    var records = AccountStore()
    let original = Account(method: .token, login: "sample", githubID: 42)
    try records.save(original, secret: "fixture")

    let wrong = Account(id: original.id, method: .oauth, login: "other", githubID: 11)
    let duplicate = Account(method: .oauth, login: "sample", githubID: 42)
    XCTAssertThrowsError(try records.save(wrong, secret: "other"))
    XCTAssertThrowsError(try records.save(duplicate, secret: "other"))
    XCTAssertEqual(records.secrets[original.id], "fixture")

    let replacement = Account(id: original.id, method: .oauth, login: "updated", githubID: 42)
    try records.save(replacement, secret: "new")
    XCTAssertEqual(records.accounts.count, 1)
    XCTAssertEqual(records.secrets[original.id], "new")
  }

  /// 토큰을 전달할 수 있는 GitHub 주소만 정규화하며 다른 호스트와 사용자 정보를 거부합니다.
  func testHTTPSOrigins() throws {
    let target = "https://github.com/owner/project.git"

    for url in [
      target, "https://github.com/owner/project", "git@github.com:owner/project.git",
      "ssh://git@github.com/owner/project.git",
    ] {
      let remote = try Remote(url)
      XCTAssertEqual(remote.url, url)
      XCTAssertEqual(remote.githubHTTPS, target)
    }

    for url in [
      "https://github.com.evil.example/a/b", "https://example.org/a/b",
      "https://github.com/a/b?token=x", "https://user@github.com/a/b",
      "https://github.com/a/b/c", "https://github.com/a/%2e%2e", "https://github.com/a/..",
    ] {
      XCTAssertThrowsError(try Remote(url))
    }

    XCTAssertNil(try Remote("ssh://git@github.com:2222/a/b").githubHTTPS)
  }

  /// 비밀번호는 지정된 서버 지문과 사용자명, 포트가 일치할 때만 조회됩니다.
  func testSSHScope() throws {
    let account = Account(method: .password, login: "user", server: "host:22", pin: "key")
    var records = AccountStore()
    try records.save(account, secret: "fixture")
    var p = Project(path: "/work", identity: "1", remote: try Remote("user@host:a/b"), pin: "key")
    p.accountID = account.id
    XCTAssertEqual(try records.credential(p), "fixture")

    p.pin = "changed"
    XCTAssertThrowsError(try records.credential(p))

    for url in [
      "other@host:a/b", "user@other:a/b", "ssh://user@host:23/a/b", "https://github.com/a/b",
    ] {
      var other = Project(path: "/work", identity: "1", remote: try Remote(url), pin: "key")
      other.accountID = account.id
      XCTAssertThrowsError(try records.credential(other))
    }
  }
}
