import AGMCore
import AGMDomain
import CSSH
import Foundation

/// 전송 협상 중 서버가 제시한 최신 SHA를 훅에 전달하고 승인한 상태를 재검사합니다.
private struct PushHook {
  let project: Project
  let head: Snapshot
  let url: String
  var failure: any Error = Failure.prePushFailed

  /// Git이 훅 경로와 실행 권한을 처리하며 전송 인증정보는 전달하지 않습니다.
  mutating func run(previous: String) -> Int32 {
    let repo = LocalRepository(project.path)
    let ref = "refs/heads/" + head.branch
    let line = [ref, head.sha, ref, previous].joined(separator: " ") + "\n"

    do {
      _ = try repo.git.call(
        ["hook", "run", "--ignore-missing", "--to-stdin=/dev/stdin", "pre-push", "--", "origin", url],
        input: Data(line.utf8), hooks: true)

      failure = Failure.changed
      try repo.validate(project)

      guard try repo.snapshot(Request(.push, project: project.path)) == head else {
        return 1
      }

      return 0
    } catch let change as RepositoryChange {
      failure = change

      return 1
    } catch {
      return 1
    }
  }
}

/// 프로젝트의 Git 객체를 재사용하고 인증정보는 libgit2 콜백에만 전달합니다.
public struct SSHTransport: Sendable {
  /// 연결이나 비밀번호를 보관하지 않는 전송기를 생성합니다.
  public init() {}

  /// 사용자 인증에 앞서 서버가 제시한 호스트 키의 SHA256 지문을 읽습니다.
  public func fingerprint(_ p: Project) throws -> String { try transfer(0, p, nil) }

  /// 등록된 지문을 대조하고 읽기 전용 연결을 시도합니다.
  public func check(_ p: Project, password: String?) throws { _ = try transfer(1, p, password) }

  /// 원격 브랜치를 가져온 뒤 로컬 저장소를 다시 검증하고 추적 참조를 갱신합니다.
  public func fetch(_ p: Project, password: String?) throws { _ = try transfer(2, p, password) }

  /// 승인한 SHA만 전송하고 보호 브랜치 또는 lease 요청의 원격 상태를 대조합니다.
  public func push(_ p: Project, password: String?, head: Snapshot, lease: String?) throws {
    _ = try transfer(3, p, password, head: head, lease: lease)
  }

  /// 연결 확인은 저장소 없이 수행하고 Fetch와 Push에만 검증한 .git 경로를 전달합니다.
  private func transfer(
    _ mode: Int32, _ p: Project, _ password: String?, head: Snapshot? = nil, lease: String? = nil
  ) throws -> String {
    let url: String

    if p.remote.isGitHub && p.accountID != nil {
      guard mode != 0, let https = p.remote.githubHTTPS, password != nil,
        p.agentFingerprint == nil else {
        throw Failure.authentication
      }

      url = https
    } else {
      guard !p.remote.isHTTPS else {
        throw Failure.authentication
      }

      url = p.remote.url
    }

    let repo = LocalRepository(p.path)

    if mode == 2 || mode == 3 {
      try repo.validate(p)
    }

    var spec = "+refs/heads/*:refs/remotes/origin/*"

    if let head {
      guard Branch.valid(head.branch), head.sha.utf8.count == 40,
        head.sha.allSatisfy({ $0.isHexDigit && !$0.isUppercase && $0.isASCII })
      else {
        throw Failure.invalid
      }

      spec = (lease == nil ? "" : "+") + head.sha + ":refs/heads/" + head.branch
    }

    var hook = head.map { PushHook(project: p, head: $0, url: url) }
    let prePush: agm_pre_push_fn? = p.hooksEnabled && head != nil ? { context, previous in
      guard let context, let previous else {
        return 1
      }

      return context.assumingMemoryBound(to: PushHook?.self).pointee?.run(
        previous: String(cString: previous)) ?? 1
    } : nil

    var tips = Data()
    var hash = [UInt8](repeating: 0, count: 32)
    let expected =
      lease
      ?? head.flatMap {
        p.matchesRule($0.branch) ? ($0.target ?? String(repeating: "0", count: 40)) : nil
      }

    /// 서버 지문 검증을 통과해야 C 전송기가 서명 콜백을 호출합니다.
    func connect(_ identity: UnsafePointer<agm_identity>?) -> Int32 {
      withUnsafeMutablePointer(to: &hook) { hookContext in
        withUnsafeMutablePointer(to: &tips) { buffer in
          agm_transport(
            mode, repo.file(""), url, mode == 0 ? "" : p.pin, password, identity,
            spec, expected ?? "", &hash,
            { context, ref, oid, previous in
              guard let context, let ref, let oid, let previous else {
                return
              }

              // update-ref -z는 이름과 SHA를 NUL로 구분하며 브랜치 이름의 바이트를 보존합니다.
              let commands = context.assumingMemoryBound(to: Data.self)
              if commands.pointee.isEmpty {
                commands.pointee.append(contentsOf: "start\0".utf8)
              }

              commands.pointee.append(contentsOf: "update ".utf8)
              commands.pointee.append(Data(bytes: ref, count: strlen(ref) + 1))
              commands.pointee.append(Data(bytes: oid, count: strlen(oid) + 1))
              commands.pointee.append(Data(bytes: previous, count: strlen(previous) + 1))
            }, buffer, prePush, hookContext)
        }
      }
    }

    let rc: Int32

    if mode != 0 && p.accountID == nil && (p.remote.isGitHub || p.agentFingerprint != nil) {
      guard password == nil, let fingerprint = p.agentFingerprint,
        let key = try AgentKey.available().first(where: { $0.fingerprint == fingerprint }) else {
        throw Failure.authentication
      }

      rc = key.withIdentity(connect)
    } else {
      rc = connect(nil)
    }

    switch rc {
    case 1 where mode == 0:
      return hash.map { String(format: "%02x", $0) }.joined()

    case 0 where mode != 0:
      break

    case 2:
      throw Failure.hostMismatch

    case 3:
      throw Failure.authentication

    case 4:
      throw Failure.stale

    case 5:
      throw Failure.rejected

    case 7:
      throw Failure.gitFailed

    case 8:
      throw hook?.failure ?? Failure.prePushFailed

    default:
      throw Failure.network
    }

    if mode == 2 && !tips.isEmpty {
      tips.append(contentsOf: "commit\0".utf8)

      try repo.validate(p)
      _ = try repo.git.call(
        ["update-ref", "--no-deref", "--stdin", "-z", "-m", "AgentGitManager fetch"],
        input: tips, hooks: p.hooksEnabled)
    }

    return ""
  }
}
