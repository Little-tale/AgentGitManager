import Foundation

/// CLI와 MCP에서 공통으로 허용하는 Git 작업입니다.
public enum Action: String, Codable, CaseIterable, Sendable {
  case projects, status, branch, fetch, pull, push, merge, rebase, conflicts, `continue`, abort

  public var writesBranch: Bool {
    ![.projects, .status, .branch, .fetch, .conflicts].contains(self)
  }

  public var tool: String {
    "agm_" + (self == .projects ? "list_projects" : self == .branch ? "branches" : rawValue)
  }
}

/// Pull 시 가져온 커밋을 현재 브랜치에 통합하는 방식입니다.
public enum Strategy: String, Codable, Sendable {
  case ff = "ff-only"
  case merge, rebase
}

/// 작업 처리기에 전달하는 인증정보 없는 요청입니다.
public struct Request: Codable, Sendable {
  public var action: Action
  public var project: String
  public var source: String?
  public var strategy: Strategy = .ff
  public var upstream = false
  public var lease: String?

  /// 기본 전략을 fast-forward 전용으로 유지한 채 작업과 프로젝트를 지정합니다.
  public init(_ action: Action, project: String) {
    self.action = action
    self.project = project
  }

  /// 작업별로 허용된 인자 조합과 브랜치, lease SHA 형식을 검증합니다.
  public func validate() throws {
    guard (action == .merge || action == .rebase) == (source != nil),
      source.map({ Branch.valid($0) }) ?? true,
      action == .push || (!upstream && lease == nil),
      lease.map({
        $0.range(of: "^[a-f0-9]{40}$", options: .regularExpression) != nil && $0.count == 40
      }) ?? true,
      action == .pull || strategy == .ff
    else {
      throw Failure.invalid
    }
  }
}

/// 원본 오류를 외부로 노출하지 않기 위한 공통 실패 코드입니다.
public enum Failure: String, Error, Codable, Sendable {
  case invalid, unknownProject, disabled, changed, dirty, detached, conflict, busy, approvalDenied,
    stale, gitFailed, hostMismatch, authentication, network, rejected, keychain, unavailable,
    noOperation, paused, unsupported, partial, prePushFailed
}

/// CLI와 MCP가 함께 사용하는 Git 작업 결과입니다.
public struct Response: Codable, Sendable {
  public let success: Bool
  public let code: String
  public let branch: String?
  public let sha: String?
  public let items: [String]
  public let diagnostic: String?

  /// 오류 유무로 성공 여부와 결과 코드를 정하고 조회 목록을 함께 담습니다.
  public init(
    _ error: Failure? = nil, branch: String? = nil, sha: String? = nil, items: [String] = [],
    change: RepositoryChange? = nil
  ) {
    success = error == nil
    code = error?.rawValue ?? "ok"
    self.branch = branch
    self.sha = sha
    self.items = items
    diagnostic = change?.explanation
  }

  /// 기존 오류 코드를 유지하고 지원하지 않는 항목의 안전한 설명만 추가합니다.
  public init(issue: UnsupportedIssue, branch: String? = nil, sha: String? = nil) {
    success = false
    code = Failure.unsupported.rawValue
    self.branch = branch
    self.sha = sha
    items = []
    diagnostic = issue.explanation
  }
}
