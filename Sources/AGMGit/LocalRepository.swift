import AGMCore
import AGMDomain
import Foundation

/// 로컬 저장소의 등록 정보와 작업 상태를 Git에서 읽습니다.
public struct LocalRepository: Repository {
  let git: Git
  let hooksEnabled: Bool

  /// 지정한 프로젝트 경로에 Git 실행기를 연결합니다.
  public init(_ path: String, hooksEnabled: Bool = false) {
    git = Git(path)
    self.hooksEnabled = hooksEnabled
  }

  /// 저장소 루트와 설정을 검사하고 등록에 필요한 식별자와 origin을 읽습니다.
  public func inspect() throws -> Project {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: git.path).resolvingSymlinksInPath()
    let dir = root.appendingPathComponent(".git")

    guard root.path == git.path, dir.resolvingSymlinksInPath().path == dir.path,
      try dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
    else {
      throw Failure.changed
    }

    let attributes = try fm.attributesOfItem(atPath: dir.path)
    let identity = "\(attributes[.systemNumber]!)" + ":" + "\(attributes[.systemFileNumber]!)"

    try validateConfiguration()

    let topLevel = try git.call(["rev-parse", "--show-toplevel"])

    guard URL(fileURLWithPath: topLevel).resolvingSymlinksInPath().path == root.path else {
      throw UnsupportedIssue.repositoryRoot
    }

    let url = try git.call(["config", "--local", "--get-all", "remote.origin.url"])

    return Project(path: git.path, identity: identity, remote: try Remote(url))
  }

  /// 저장소가 교체됐거나 origin이 바뀌면 재등록을 요구합니다.
  public func validate(_ project: Project) throws {
    let actual = try inspect()

    guard actual.identity == project.identity, actual.remote == project.remote else {
      throw Failure.changed
    }
  }

  /// 저장소의 Git 메타데이터 디렉터리 아래 경로를 구성합니다.
  func file(_ path: String) -> String { git.path + "/.git/" + path }

  /// 진행 중인 작업을 나타내는 Git 상태 파일이나 디렉터리를 확인합니다.
  func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: file(path)) }

  /// 지정한 참조가 가리키는 커밋의 전체 SHA를 구합니다.
  func oid(_ ref: String) throws -> String {
    try git.call(["rev-parse", "--verify", "--end-of-options", ref + "^{commit}"])
  }

  /// 병합 헤드나 리베이스 상태 디렉터리가 있는지 확인합니다.
  public func inProgress() -> Bool { exists("MERGE_HEAD") || exists("rebase-merge") }

  /// 리베이스 중에는 원래 브랜치 이름을 복원하고 요청별 대상 커밋을 조회합니다.
  public func snapshot(_ request: Request) throws -> Snapshot {
    let ref = try git.call(["symbolic-ref", "HEAD"], allowFailure: true)

    guard ref.isEmpty || ref.hasPrefix("refs/heads/") else {
      throw Failure.detached
    }

    var branch = String(ref.dropFirst("refs/heads/".count))

    if branch.isEmpty && exists("rebase-merge/head-name") {
      let name = try String(contentsOfFile: file("rebase-merge/head-name"), encoding: .utf8)
        .trimmingCharacters(in: .newlines)

      guard name.hasPrefix("refs/heads/") else {
        throw Failure.detached
      }

      branch = String(name.dropFirst(11))
    }

    guard Branch.valid(branch) else {
      throw Failure.detached
    }

    let target: String?

    switch request.action {
    case .merge, .rebase:
      guard let source = request.source else {
        throw Failure.invalid
      }

      target = try oid(
        source.hasPrefix("origin/") ? "refs/remotes/" + source : "refs/heads/" + source)

    case .push:
      target = try? oid("refs/remotes/origin/" + branch)

    case .pull:
      target = try oid("refs/remotes/origin/" + branch)

    case .continue, .abort:
      target =
        exists("MERGE_HEAD")
        ? try oid("MERGE_HEAD")
        : try String(contentsOfFile: file("rebase-merge/onto"), encoding: .utf8).trimmingCharacters(
          in: .newlines)

    default:
      target = nil
    }

    return try Snapshot(branch, oid("HEAD"), target)
  }

  /// Git에서 미해결 상태로 표시한 파일 이름만 조회합니다.
  public func conflicts() throws -> [String] {
    try git.lines(["diff", "--name-only", "--diff-filter=U"])
  }
}
