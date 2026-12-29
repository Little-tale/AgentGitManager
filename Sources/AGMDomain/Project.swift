import Foundation

/// 작업 요청에서 허용하는 브랜치 이름의 형식을 정의합니다.
public enum Branch {
  /// 옵션이나 리비전 표현식으로 해석될 수 있는 이름을 거부합니다.
  public static func valid(_ s: String) -> Bool {
    !s.isEmpty && s.utf8.count <= 240 && s != "HEAD" && !s.hasPrefix("-") && !s.contains("..")
      && !s.hasSuffix(".") && s.allSatisfy { $0.isLetter || $0.isNumber || "-_/.".contains($0) }
      && s.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
        !$0.isEmpty && !$0.hasPrefix(".") && !$0.hasSuffix(".lock")
      }
  }
}

/// 사용자가 승인한 로컬 저장소와 SSH 서버, 보호 브랜치 규칙을 묶습니다.
public struct Project: Codable, Sendable, Identifiable, Equatable {
  public let id: UUID
  public let path: String
  public package(set) var identity: String
  public let remote: Remote
  public var pin: String
  public private(set) var alias: String?
  public var accountID: UUID?
  public var agentFingerprint: String?
  public var enabled = true
  public static let defaultRules = ["main", "master", "dev", "release", "release/*"]
  public var protected = Self.defaultRules
  private var protectionDisabled: Bool?
  private var trustedHooks: Bool?

  /// 기존 등록은 사용자가 직접 허용하기 전까지 저장소 스크립트를 실행하지 않습니다.
  public var hooksEnabled: Bool {
    get { trustedHooks == true }
    set { trustedHooks = newValue ? true : nil }
  }

  /// 이전 등록은 기존 규칙을 그대로 적용하며 명시적으로 꺼도 규칙은 보존합니다.
  public var protectionEnabled: Bool {
    get { protectionDisabled != true && !protected.isEmpty }
    set {
      if newValue && protected.isEmpty {
        protected = Self.defaultRules
      }

      protectionDisabled = newValue || protected.isEmpty ? nil : true
    }
  }

  public var usesDeviceNumber: Bool { !identity.hasPrefix("v2:") }

  public var name: String { URL(fileURLWithPath: path).lastPathComponent }

  public var displayName: String { alias ?? name }

  /// 양끝 공백을 제거하고 빈 별칭은 폴더명으로 되돌립니다.
  public mutating func setAlias(_ input: String) {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    alias = value.isEmpty || value == name ? nil : value
  }

  /// 새 등록에 고유 ID를 부여하고 경로와 저장소 식별 정보를 보관합니다.
  public init(path: String, identity: String, remote: Remote, pin: String = "") {
    id = UUID()
    self.path = path
    self.identity = identity
    self.remote = remote
    self.pin = pin
  }

  /// 사용자가 승인 모드를 켜고 대상 브랜치가 규칙에 해당할 때 인증을 요청합니다.
  public func protects(_ branch: String) -> Bool {
    protectionEnabled && matchesRule(branch)
  }

  /// 승인 모드와 독립적으로 Push 시 원격 변경을 감지할 브랜치를 판별합니다.
  public func matchesRule(_ branch: String) -> Bool {
    protected.contains {
      $0 == branch || ($0.hasSuffix("/*") && branch.hasPrefix(String($0.dropLast())))
    }
  }
}

/// 승인 이후 브랜치나 대상 커밋이 바뀌었는지 대조하는 기준입니다.
public struct Snapshot: Equatable, Sendable {
  public let branch: String
  public let sha: String
  public let target: String?

  /// 현재 HEAD와 작업에 따라 선택한 대상 커밋을 기록합니다.
  public init(_ branch: String, _ sha: String, _ target: String? = nil) {
    self.branch = branch
    self.sha = sha
    self.target = target
  }
}
