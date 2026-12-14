import Foundation

/// 프로젝트가 UUID로 참조하는 계정입니다. 화면과 프로젝트에는 인증 비밀을 전달하지 않습니다.
public struct Account: Codable, Identifiable, Equatable, Sendable {
  /// 서버에 연결할 때 사용할 인증 방식을 구분합니다.
  public enum Method: String, Codable, Sendable, CaseIterable {
    case token = "Personal Access Token"
    case oauth = "OAuth"
    case password = "Password"
  }

  public let id: UUID
  public let method: Method
  public let login: String
  public let githubID: Int?
  public let server: String
  public let pin: String
  public var isDefault: Bool

  public var isGitHub: Bool { method != .password }

  public var service: String { isGitHub ? "GitHub" : server }

  public var group: String { isGitHub ? "github.com" : login + "@" + server }

  public var hostFingerprint: String { Self.fingerprint(pin) }

  /// SSH 서버 지문을 OpenSSH와 같은 형식으로 표시합니다.
  public static func fingerprint(_ pin: String) -> String {
    let hex = Array(pin.utf8)

    guard hex.count == 64 else {
      return ""
    }

    let bytes = stride(from: 0, to: hex.count, by: 2).compactMap { i in
      UInt8(String(decoding: hex[i...i + 1], as: UTF8.self), radix: 16)
    }

    return "SHA256:" + Data(bytes).base64EncodedString().replacingOccurrences(of: "=", with: "")
  }

  /// GitHub의 고정 사용자 번호 또는 SSH 서버와 지문을 계정에 연결합니다.
  public init(
    id: UUID = UUID(), method: Method, login: String, githubID: Int? = nil,
    server: String = "", pin: String = "", isDefault: Bool = false
  ) {
    self.id = id
    self.method = method
    self.login = login
    self.githubID = githubID
    self.server = server
    self.pin = pin
    self.isDefault = isDefault
  }

  /// GitHub는 표준 저장소 주소만, SSH는 같은 사용자와 호스트 키만 허용합니다.
  public func matches(_ project: Project) -> Bool {
    if isGitHub {
      return project.remote.githubHTTPS != nil
    }

    return !project.remote.isGitHub && project.remote.account == group && !pin.isEmpty
      && project.pin == pin
  }
}
