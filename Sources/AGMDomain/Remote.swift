import Foundation

/// GitHub HTTPS 또는 SSH 원격 주소 원문과 인증정보 공유에 쓰는 계정 식별자입니다.
public struct Remote: Codable, Sendable, Equatable {
  public let url: String
  public let account: String

  public var isHTTPS: Bool { url.hasPrefix("https://") }

  public var isGitHub: Bool { isHTTPS || account.hasPrefix("git@github.com:") }

  /// 표준 GitHub origin에서 소유자와 저장소만 추출합니다. 원본 주소는 보존합니다.
  public var githubHTTPS: String? {
    guard isHTTPS || account == "git@github.com:22" else {
      return nil
    }

    let prefixes = [
      "https://github.com/", "git@github.com:", "ssh://git@github.com/",
      "ssh://git@github.com:22/",
    ]

    guard let prefix = prefixes.first(where: { url.lowercased().hasPrefix($0) }) else {
      return nil
    }

    var path = String(url.dropFirst(prefix.count))

    if path.hasSuffix("/") {
      path.removeLast()
    }

    if path.hasSuffix(".git") {
      path.removeLast(4)
    }

    guard path.range(of: #"^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$"#, options: .regularExpression) != nil,
      !path.hasSuffix("/."), !path.hasSuffix("/.."), !path.contains(where: { $0.isWhitespace })
    else {
      return nil
    }

    return "https://github.com/" + path + ".git"
  }

  /// 사용자명이 명시된 SSH 또는 SCP 형식의 주소를 검증하고 기본 포트 22를 적용합니다.
  public init(_ input: String) throws {
    if input.hasPrefix("https://") {
      account = "https://github.com"
      url = input

      guard githubHTTPS != nil else {
        throw Failure.invalid
      }

      return
    }

    // scp 스타일 주소는 서버의 홈 기준 경로이므로 원래 형식을 보존합니다.
    let ssh = input.hasPrefix("ssh://")
    let raw = ssh ? String(input.dropFirst(6)) : input
    let parts = raw.split(
      separator: ssh ? "/" : ":", maxSplits: 1, omittingEmptySubsequences: false)

    guard parts.count == 2 else {
      throw Failure.invalid
    }

    let auth = parts[0].split(separator: "@", omittingEmptySubsequences: false)

    guard auth.count == 2 else {
      throw Failure.invalid
    }

    let host = auth[1].split(separator: ":", omittingEmptySubsequences: false)
    let user = String(auth[0])

    guard host.count == 1 || (ssh && host.count == 2),
      user.range(of: "^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$", options: .regularExpression) != nil,
      String(host[0]).range(of: "^[a-zA-Z0-9][a-zA-Z0-9.-]*$", options: .regularExpression) != nil,
      !input.contains(where: { $0.isWhitespace || $0.isNewline }),
      Branch.valid(String(parts[1].drop(while: { $0 == "/" })))
    else {
      throw Failure.invalid
    }

    let port = host.count == 1 ? 22 : Int(host[1]) ?? 0

    guard (1...65535).contains(port) else {
      throw Failure.invalid
    }

    if host[0].lowercased() == "github.com", user != "git" {
      throw Failure.invalid
    }

    account = "\(user)@\(host[0].lowercased()):\(port)"
    url = input
  }
}
