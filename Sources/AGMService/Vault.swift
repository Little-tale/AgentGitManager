import AGMCore
import AGMDomain
import AGMGit
import AGMWire
import Foundation
import Security

/// 프로젝트 승인 정보와 계정별 비밀번호를 앱 전용 키체인에 보관합니다.
public final class Vault: Registry, @unchecked Sendable {
  /// 키체인 항목에 대한 복합 작업을 직렬화할 저장소를 생성합니다.
  public init() {}
  private let lock = NSLock()

  /// 빌드 환경별 서비스 이름과 항목 키로 키체인 검색 조건을 구성합니다.
  private func query(_ key: String) -> [String: Any] {
    [
      kSecUseDataProtectionKeychain as String: true,
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Wire.name,
      kSecAttrAccount as String: key,
    ]
  }

  /// 항목이 없으면 nil을 반환하고 접근 실패는 별도 오류로 구분합니다.
  private func read<T: Decodable>(_ key: String) throws -> T? {
    var q = query(key)
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &item)

    if status == errSecItemNotFound {
      return nil
    }

    guard status == errSecSuccess, let bytes = item as? Data else {
      throw Failure.keychain
    }

    return try JSONDecoder().decode(T.self, from: bytes)
  }

  /// 기존 항목을 갱신하며 새 항목은 이 기기가 잠금 해제된 동안에만 읽도록 저장합니다.
  private func store<T: Encodable>(_ value: T, _ key: String) throws {
    var q = query(key)
    let updates = [kSecValueData as String: try JSONEncoder().encode(value)]
    let status = SecItemUpdate(q as CFDictionary, updates as CFDictionary)

    if status == errSecItemNotFound {
      q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      q.merge(updates) { _, new in new }

      guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else {
        throw Failure.keychain
      }
    } else if status != errSecSuccess {
      throw Failure.keychain
    }
  }

  /// 이미 삭제된 키체인 항목도 삭제 성공으로 처리합니다.
  private func remove(_ key: String) throws {
    let status = SecItemDelete(query(key) as CFDictionary)

    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw Failure.keychain
    }
  }

  /// SSH 계정과 호스트 키 지문이 모두 같을 때만 인증정보를 공유합니다.
  private func key(_ p: Project) -> String { "credential:" + p.remote.account + ":" + p.pin }

  /// 등록된 전체 프로젝트를 한 번에 읽습니다.
  public func projects() throws -> [Project] { try lock.withLock { try read("projects") ?? [] } }

  /// 인증 서비스에서 사용할 비밀번호를 조회하며 값이 없으면 실행을 중단합니다.
  func password(_ p: Project) throws -> String {
    try lock.withLock {
      if p.accountID != nil {
        return try accountStore().credential(p)
      }

      guard let password: String = try read(key(p)) else {
        throw Failure.keychain
      }

      return password
    }
  }

  /// 자동 전환과 사용자가 승인한 재연결 모두 저장 직전에 디스크와 등록 상태를 대조합니다.
  public func migrateIdentity(_ original: Project, confirmed: Project? = nil) throws {
    guard original.usesDeviceNumber else {
      throw RepositoryChange.registrationChanged
    }

    let repo = LocalRepository(original.path)
    let current = try repo.reviewedProject(original, confirmingDevice: confirmed != nil)

    if let confirmed, confirmed != current {
      throw RepositoryChange.registrationChanged
    }

    guard current != original else {
      return
    }

    try lock.withLock {
      var list: [Project] = try read("projects") ?? []
      try Self.replaceIdentity(in: &list, original: original, current: current)
      try store(list, "projects")
    }
  }

  /// 프로젝트 목록에서 확인한 행의 식별자만 바꾸고 별도 자격 증명과 재개 기록은 보존합니다.
  static func replaceIdentity(in list: inout [Project], original: Project, current: Project) throws {
    guard let index = list.firstIndex(of: original) else {
      throw RepositoryChange.registrationChanged
    }

    var updated = original
    updated.identity = current.identity

    guard updated == current else {
      throw RepositoryChange.registrationChanged
    }

    list[index] = updated
  }

  /// 같은 경로의 중복 등록을 거부하고 지정된 경우에만 비밀번호를 교체합니다.
  func save(_ p: Project, password: String? = nil) throws {
    try lock.withLock {
      var list: [Project] = try read("projects") ?? []

      guard !list.contains(where: { $0.path == p.path && $0.id != p.id }) else {
        throw Failure.changed
      }

      if let saved = list.first(where: { $0.id == p.id }), saved.identity != p.identity {
        throw RepositoryChange.registrationChanged
      }

      if p.accountID != nil {
        _ = try accountStore().credential(p)
      }

      if let password {
        try store(password, key(p))
      }

      let previous = list.first { $0.id == p.id }
      list.removeAll { $0.id == p.id }
      list.append(p)
      try store(list, "projects")

      if let previous, p.accountID != nil {
        try removeUnusedPassword(previous, remaining: list)
      }
    }
  }

  /// 같은 잠금 안에서 최신 등록을 대조하고 표시 이름, 활성 상태와 실행 정책만 갱신합니다.
  public func updatePolicy(_ project: Project) throws {
    try lock.withLock {
      var list: [Project] = try read("projects") ?? []

      guard let index = list.firstIndex(where: { $0.id == project.id }) else {
        throw Failure.changed
      }

      list[index].setAlias(project.alias ?? "")
      list[index].enabled = project.enabled
      list[index].hooksEnabled = project.hooksEnabled
      list[index].protected = project.protected
      list[index].protectionEnabled = project.protectionEnabled

      guard list[index] == project else {
        throw Failure.changed
      }

      try store(list, "projects")
    }
  }

  /// 계정 전환이나 등록 해제 후 직접 저장한 암호의 마지막 참조를 정리합니다.
  private func removeUnusedPassword(_ p: Project, remaining: [Project]) throws {
    guard p.accountID == nil, !p.remote.isGitHub,
      !remaining.contains(where: { $0.accountID == nil && key($0) == key(p) }) else {
      return
    }

    try remove(key(p))
  }

  /// 프로젝트별 암호만 정리하고 별도 등록한 계정은 유지합니다.
  public func delete(_ p: Project) throws {
    try lock.withLock {
      let list: [Project] = try read("projects") ?? []
      let remaining = list.filter { $0.id != p.id }
      try store(remaining, "projects")
      try remove("pending:" + p.id.uuidString)

      try removeUnusedPassword(p, remaining: remaining)
    }
  }

  /// 충돌로 중단된 작업의 원래 브랜치를 조회합니다.
  public func pending(_ id: UUID) throws -> String? {
    try lock.withLock { try read("pending:" + id.uuidString) }
  }

  /// 재개할 브랜치를 저장하거나 작업 완료 후 해당 기록을 삭제합니다.
  public func remember(_ branch: String?, for id: UUID) throws {
    try lock.withLock {
      let k = "pending:" + id.uuidString

      if let branch {
        try store(branch, k)
      } else {
        try remove(k)
      }
    }
  }
}

/// 키체인에서만 직렬화하는 계정 목록입니다. 인증정보와 표시 정보는 함께 갱신합니다.
struct AccountStore: Codable {
  var accounts: [Account] = []
  var secrets: [UUID: String] = [:]

  /// 재인증은 동일 GitHub 사용자 또는 같은 SSH 서버와 사용자로 제한합니다.
  mutating func save(_ account: Account, secret: String) throws {
    guard !secret.isEmpty, !secret.utf8.contains(0) else {
      throw Failure.invalid
    }

    if let old = accounts.first(where: { $0.id == account.id }) {
      guard old.group == account.group, old.githubID == account.githubID,
        old.pin == account.pin
      else {
        throw Failure.changed
      }
    }

    if account.isGitHub {
      guard account.githubID != nil,
        !accounts.contains(where: { $0.githubID == account.githubID && $0.id != account.id })
      else {
        throw Failure.changed
      }
    } else {
      guard
        !accounts.contains(where: {
          $0.group == account.group && $0.pin == account.pin && $0.id != account.id
        })
      else {
        throw Failure.changed
      }

      guard !account.pin.isEmpty else {
        throw Failure.invalid
      }
    }

    accounts.removeAll { $0.id == account.id }
    accounts.append(account)
    secrets[account.id] = secret

    if account.isDefault || !accounts.contains(where: { $0.group == account.group && $0.isDefault })
    {
      makeDefault(account)
    }
  }

  /// 기본 계정은 새 프로젝트에서만 미리 선택하며 이미 연결된 프로젝트는 유지합니다.
  mutating func makeDefault(_ account: Account) {
    for index in accounts.indices where accounts[index].group == account.group {
      accounts[index].isDefault = accounts[index].id == account.id
    }
  }

  /// 연결된 프로젝트를 먼저 해제해야 계정과 인증정보를 삭제할 수 있습니다.
  mutating func delete(_ id: UUID, projects: [Project]) throws {
    guard !projects.contains(where: { $0.accountID == id }),
      let account = accounts.first(where: { $0.id == id })
    else {
      throw Failure.busy
    }

    accounts.removeAll { $0.id == id }
    secrets[id] = nil

    if account.isDefault, let next = accounts.first(where: { $0.group == account.group }) {
      makeDefault(next)
    }
  }

  /// 선택한 계정과 대상이 맞을 때만 비밀번호 또는 토큰을 반환합니다.
  func credential(_ project: Project) throws -> String {
    guard let id = project.accountID, project.agentFingerprint == nil,
      let account = accounts.first(where: { $0.id == id }), account.matches(project),
      let secret = secrets[id]
    else {
      throw Failure.authentication
    }

    return secret
  }
}

/// UI에는 비밀이 없는 계정 목록과 계정 관리 동작만 제공합니다.
extension Vault {
  /// 첫 실행 시 빈 목록으로 시작하며 기존 프로젝트별 비밀번호는 그대로 둡니다.
  private func accountStore() throws -> AccountStore {
    try read("accounts") ?? AccountStore()
  }

  /// 인증정보를 제외한 화면 표시용 계정을 읽습니다.
  public func accounts() throws -> [Account] {
    try lock.withLock { try accountStore().accounts }
  }

  /// 저장할 계정과 인증정보를 하나의 키체인 항목으로 교체합니다.
  func saveAccount(_ account: Account, secret: String) throws {
    try lock.withLock {
      var records = try accountStore()
      try records.save(account, secret: secret)
      try store(records, "accounts")
    }
  }

  /// 선택한 계정을 같은 서버의 신규 프로젝트에 우선 제안합니다.
  public func makeDefault(_ account: Account) throws {
    try lock.withLock {
      var records = try accountStore()

      guard records.accounts.contains(account) else {
        throw Failure.changed
      }

      records.makeDefault(account)
      try store(records, "accounts")
    }
  }

  /// 프로젝트 참조와 삭제를 같은 잠금으로 보호합니다.
  public func deleteAccount(_ id: UUID) throws {
    try lock.withLock {
      var records = try accountStore()
      try records.delete(id, projects: read("projects") ?? [])
      try store(records, "accounts")
    }
  }

  /// 서비스의 계정 확인 요청에 한해서만 저장된 비밀을 반환합니다.
  func secret(_ account: Account) throws -> String {
    try lock.withLock {
      let records = try accountStore()

      guard records.accounts.contains(account), let value = records.secrets[account.id] else {
        throw Failure.keychain
      }

      return value
    }
  }
}
