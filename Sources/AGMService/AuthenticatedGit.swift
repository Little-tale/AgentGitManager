import AGMCore
import AGMDomain
import AGMGit

/// 키체인에서 인증정보를 조회해 원격 전송기에 전달하는 서비스 어댑터입니다.
public struct AuthenticatedGit: Transport {
  private let vault: Vault
  private let ssh = SSHTransport()

  /// 앱의 등록 정보와 인증정보를 관리하는 키체인 저장소를 연결합니다.
  public init(vault: Vault) { self.vault = vault }

  /// SSH Agent는 키 서명만 사용하고 계정 연결 시 해당 계정의 토큰 또는 암호만 조회합니다.
  private func credential(_ p: Project) throws -> String? {
    if p.remote.isGitHub && p.accountID == nil {
      return nil
    }

    guard p.agentFingerprint == nil else {
      throw Failure.invalid
    }

    return try vault.password(p)
  }

  /// 등록 계정의 인증정보로 원격 추적 브랜치를 갱신합니다.
  public func fetch(_ p: Project) throws {
    try ssh.fetch(p, password: credential(p))
  }

  /// 현재 프로젝트에 연결된 계정으로 승인된 커밋을 전송합니다.
  public func push(_ p: Project, head: Snapshot, lease: String?) throws {
    try ssh.push(p, password: credential(p), head: head, lease: lease)
  }

  /// 저장소 등록 정보를 대조한 후 등록한 인증 방식으로 읽기 연결을 확인합니다.
  public func test(_ p: Project) throws {
    try LocalRepository(p.path).validate(p)
    try ssh.check(p, password: credential(p))
  }

  /// 선택한 키 또는 비밀번호로 인증하고 저장소가 그대로일 때만 등록합니다.
  public func register(_ p: Project, password: String?) throws {
    let repo = LocalRepository(p.path)
    try repo.validate(p)

    if let password,
      p.accountID != nil || p.remote.isGitHub || password.isEmpty || password.utf8.contains(0)
    {
      throw Failure.invalid
    }

    try ssh.check(p, password: password ?? credential(p))
    try repo.validate(p)
    try vault.save(p, password: password)
  }
}

/// 일반 SSH 계정은 실제 저장소를 고르기 전 호스트 키부터 확인합니다.
extension AuthenticatedGit {
  /// 원격 명령이나 사용자 인증을 시도하기 전에 서버 지문만 가져옵니다.
  public func probe(login: String, server: String) throws -> Account {
    let remote = try Remote("ssh://" + login + "@" + server + "/probe")

    guard !remote.isGitHub, !server.contains("/"), !server.contains("@") else {
      throw Failure.invalid
    }

    let project = Project(path: "/", identity: "", remote: remote)
    let pin = try ssh.fingerprint(project)
    let address = String(remote.account.dropFirst(login.count + 1))

    return Account(method: .password, login: login, server: address, pin: pin)
  }

  /// 새 계정과 변경된 암호는 연결된 저장소가 있다면 읽기 인증 후에만 저장합니다.
  public func saveSSH(_ account: Account, password: String) async throws {
    guard !account.isGitHub, !password.isEmpty, !password.utf8.contains(0) else {
      throw Failure.invalid
    }

    for project in try vault.projects() where project.accountID == account.id {
      guard account.matches(project) else {
        throw Failure.changed
      }

      try LocalRepository(project.path).validate(project)
      try ssh.check(project, password: password)
    }

    try Task.checkCancellation()
    try vault.saveAccount(account, secret: password)
  }
}
