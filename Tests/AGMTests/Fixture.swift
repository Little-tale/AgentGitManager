import AGMCore
import AGMDomain
import Foundation

@testable import AGMGit

/// 실제 계정 없이 로컬 Git 작업과 인증 거절을 검증하는 임시 저장소입니다.
final class Fixture: Registry, Transport, @unchecked Sendable {
  let root: URL
  let git: Git
  let project: Project
  let lock = NSLock()
  private var branch: String?

  /// 임시 디렉터리에 테스트 브랜치와 최초 커밋을 생성합니다.
  init(_ remote: String = "git@example.invalid:org/test.git", protection: Bool = true) throws {
    root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
      UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    git = Git(root.path)

    for args in [
      ["init", "-b", "feature"], ["config", "user.name", "Fixture"],
      ["config", "user.email", "test@example.invalid"], ["remote", "add", "origin", remote],
      ["commit", "--allow-empty", "-m", "initial"],
    ] { _ = try git.call(args) }
    var registration = try LocalRepository(root.path).inspect()
    registration.protectionEnabled = protection
    project = registration
  }

  /// 테스트가 사용한 임시 저장소만 정리합니다.
  deinit { try? FileManager.default.removeItem(at: root) }

  /// 같은 파일의 내용을 바꿔 분기와 충돌을 재현합니다.
  func commit(_ text: String) throws {
    try text.write(to: root.appendingPathComponent("file"), atomically: true, encoding: .utf8)
    _ = try git.call(["add", "file"])
    _ = try git.call(["commit", "-m", "fixture"])
  }

  /// 이 테스트에서 생성한 프로젝트만 등록된 것으로 반환합니다.
  func projects() -> [Project] { [project] }

  /// 키체인 접근을 거절한 Fetch를 재현합니다.
  func fetch(_ p: Project) throws { throw Failure.keychain }

  /// 키체인 접근을 거절한 Push를 재현합니다.
  func push(_ p: Project, head: Snapshot, lease: String?) throws { throw Failure.keychain }

  /// 테스트 중 중단된 브랜치를 읽습니다.
  func pending(_ id: UUID) -> String? { lock.withLock { branch } }

  /// 충돌 처리 상태를 메모리에만 보관합니다.
  func remember(_ value: String?, for id: UUID) { lock.withLock { branch = value } }

  /// 기본적으로 보호 브랜치 승인을 거부하는 작업 처리기를 만듭니다.
  func manager(_ approve: @escaping Approval = { _, _, _ in false }) -> Manager {
    Manager(
      registry: self, transport: self, factory: { LocalRepository($0.path) },
      approve: approve)
  }

  /// 현재 임시 저장소를 대상으로 요청을 구성합니다.
  func request(_ action: Action, _ src: String? = nil) -> Request {
    var r = Request(action, project: root.path)
    r.source = src

    return r
  }
}
