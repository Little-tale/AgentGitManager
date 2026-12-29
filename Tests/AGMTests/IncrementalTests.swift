import AGMDomain
import XCTest

@testable import AGMGit

/// 독립된 두 프로젝트가 같은 SSH 원격과 변경분만 주고받는지 확인합니다.
final class IncrementalTests: XCTestCase {
  /// 큰 파일을 포함한 첫 전송 이후 작은 변경과 반복 조회의 전송량을 측정합니다.
  func testIncrementalTransfer() throws {
    let env = ProcessInfo.processInfo.environment

    guard let port = env["AGM_FIXTURE_PORT"], UInt16(port) != nil,
      let metrics = env["AGM_FIXTURE_METRICS"]
    else {
      throw XCTSkip("Use Tests/Fixtures/ssh.py")
    }

    /// 격리 서버가 누적한 전송량에서 해당 방향의 바이트 수만 합산합니다.
    func bytes(_ direction: String) throws -> Int {
      let lines = try String(contentsOfFile: metrics, encoding: .ascii).split(separator: "\n")

      return lines.filter { $0.hasPrefix(direction + " ") }
        .compactMap { Int($0.dropFirst(direction.count + 1)) }.reduce(0, +)
    }

    let remote = "ssh://fixture@127.0.0.1:\(port)/repo.git"
    let sender = try Fixture(remote)
    let receiver = try Fixture(remote)
    let transport = SSHTransport()
    let repo = LocalRepository(sender.root.path)
    var source = sender.project
    var target = receiver.project
    source.pin = try transport.fingerprint(source)
    target.pin = source.pin

    _ = try sender.git.call(["switch", "-c", "measure"])
    let random = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/urandom"))

    defer { try? random.close() }

    let size = 8 * 1024 * 1024
    let data = try XCTUnwrap(random.read(upToCount: size))
    XCTAssertEqual(data.count, size)
    try data.write(to: sender.root.appendingPathComponent("big"))
    _ = try sender.git.call(["add", "big"])
    try sender.commit("first")

    let first = try repo.snapshot(sender.request(.push))
    try sender.commit("second")
    let second = try repo.snapshot(sender.request(.push))

    // HEAD가 바뀐 뒤에도 전송기는 승인된 첫 SHA만 선택해야 합니다.
    try transport.push(source, password: "test-only", head: first, lease: nil)
    let original = try receiver.git.call(["rev-parse", "HEAD"])
    let fetchHead = receiver.root.appendingPathComponent(".git/FETCH_HEAD")
    try "keep".write(to: fetchHead, atomically: true, encoding: .utf8)
    _ = try receiver.git.call(["tag", "preserved"])
    _ = try receiver.git.call([
      "config", "remote.origin.fetch", "+refs/heads/*:refs/heads/unwanted/*",
    ])
    let config = try receiver.git.call(["config", "--local", "--list"])

    let start = try bytes("fetch")
    try transport.fetch(target, password: "test-only")
    let initial = try bytes("fetch")
    XCTAssertGreaterThan(initial - start, size / 2)
    XCTAssertEqual(try receiver.git.call(["rev-parse", "origin/measure"]), first.sha)

    try transport.fetch(target, password: "test-only")
    let repeated = try bytes("fetch")
    XCTAssertLessThan(repeated - initial, 65536)

    let beforePush = try bytes("push")
    try transport.push(source, password: "test-only", head: second, lease: nil)
    let pushed = try bytes("push") - beforePush
    XCTAssertLessThan(pushed, 65536)

    try transport.fetch(target, password: "test-only")
    let fetched = try bytes("fetch") - repeated
    XCTAssertLessThan(fetched, 65536)
    print("Fetch bytes first=\(initial - start) repeat=\(repeated - initial) delta=\(fetched) pushDelta=\(pushed)")

    XCTAssertEqual(try receiver.git.call(["rev-parse", "origin/measure"]), second.sha)
    XCTAssertEqual(try receiver.git.call(["rev-parse", "HEAD"]), original)
    XCTAssertEqual(try receiver.git.call(["rev-parse", "preserved"]), original)
    XCTAssertEqual(try receiver.git.call(["config", "--local", "--list"]), config)
    XCTAssertEqual(try String(contentsOf: fetchHead, encoding: .utf8), "keep")
    XCTAssertEqual(try receiver.git.call(["status", "--porcelain"]), "")
    XCTAssertTrue(try receiver.git.lines(["for-each-ref", "refs/heads/unwanted"]).isEmpty)
    _ = try receiver.git.call(["fsck", "--connectivity-only"])

    // 추적 참조가 실제 로컬 브랜치를 가리키더라도 해당 브랜치를 덮어쓰지 않습니다.
    _ = try receiver.git.call([
      "symbolic-ref", "refs/remotes/origin/measure", "refs/heads/feature",
    ])
    XCTAssertThrowsError(try transport.fetch(target, password: "test-only")) { error in
      XCTAssertEqual(error as? Failure, .gitFailed)
    }
    XCTAssertEqual(try receiver.git.call(["rev-parse", "HEAD"]), original)
  }

  /// 전송 직전에 원격 주소가 변경되면 네트워크에 연결하기 전에 거절합니다.
  func testRevalidateBeforeTransfer() throws {
    let fixture = try Fixture()
    let transport = SSHTransport()
    let repo = LocalRepository(fixture.project.path)
    let head = try repo.snapshot(fixture.request(.push))

    _ = try fixture.git.call(["remote", "set-url", "origin", "git@example.invalid:other.git"])

    XCTAssertThrowsError(try transport.fetch(fixture.project, password: nil)) { error in
      XCTAssertEqual(error as? RepositoryChange, .originChanged)
    }

    XCTAssertThrowsError(try transport.push(fixture.project, password: nil, head: head, lease: nil)) { error in
      XCTAssertEqual(error as? RepositoryChange, .originChanged)
    }
  }
}
