import AGMCore
import AGMDomain
import CSSH
import Foundation

/// 임시 bare 저장소와 libgit2 콜백을 이용해 SSH 및 GitHub HTTPS 원격 작업을 수행합니다.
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

  /// 인증은 임시 bare 저장소에서 처리하며 작업이 끝나면 임시 디렉터리를 정리합니다.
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

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])

    defer { try? FileManager.default.removeItem(at: dir) }
    let bare = Git(dir.path)
    let local = Git(p.path)
    _ = try bare.call(["init", "--bare", "--template="])
    var spec = "+refs/heads/*:refs/heads/*"

    if let head {
      let ref = "refs/heads/" + head.branch
      _ = try bare.call(["fetch", "--no-tags", p.path, head.sha + ":refs/heads/outgoing"])
      spec = (lease == nil ? "" : "+") + "refs/heads/outgoing:" + ref
    }

    var hash = [UInt8](repeating: 0, count: 32)
    let expected =
      lease
      ?? head.flatMap {
        p.matchesRule($0.branch) ? ($0.target ?? String(repeating: "0", count: 40)) : nil
      }

    /// 서버 지문 검증을 통과해야 C 전송기가 서명 콜백을 호출합니다.
    func connect(_ identity: UnsafePointer<agm_identity>?) -> Int32 {
      agm_transport(
        mode, dir.path, url, mode == 0 ? "" : p.pin, password, identity,
        spec, expected ?? "", &hash)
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

    default:
      throw Failure.network
    }

    if mode == 2 {
      try LocalRepository(p.path).validate(p)
      _ = try local.call([
        "fetch", "--no-tags", "--no-write-fetch-head", dir.path,
        "+refs/heads/*:refs/remotes/origin/*",
      ])
    }

    return ""
  }
}
