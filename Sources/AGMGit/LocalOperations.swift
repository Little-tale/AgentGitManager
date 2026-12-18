import AGMDomain
import Foundation

/// 검증이 끝난 요청을 로컬 Git 명령으로 변환합니다.
extension LocalRepository {
  /// Push 이후 추적 참조를 갱신하지 못하면 원격 성공과 구분하도록 partial을 반환합니다.
  public func perform(_ r: Request, _ head: Snapshot) throws -> [String] {
    switch r.action {
    case .projects:
      throw Failure.invalid

    case .branch:
      return try git.lines([
        "for-each-ref", "--format=%(refname:short)", "refs/heads", "refs/remotes/origin",
      ])

    case .status:
      return try git.lines(["status", "--porcelain", "--untracked-files=normal"])

    case .conflicts:
      return try conflicts()

    case .fetch:
      break

    case .push:
      do {
        _ = try git.call([
          "update-ref", "--no-deref", "refs/remotes/origin/" + head.branch, head.sha,
          head.target ?? String(repeating: "0", count: 40),
        ], hooks: hooksEnabled)

        if r.upstream {
          _ = try git.call(["branch", "--set-upstream-to=origin/" + head.branch, head.branch])
        }
      } catch {
        throw Failure.partial
      }

    case .merge, .rebase, .pull:
      guard let target = head.target else {
        throw Failure.invalid
      }

      guard try git.call(["status", "--porcelain"]).isEmpty else {
        throw Failure.dirty
      }

      let mode: Strategy = r.action == .pull ? r.strategy : r.action == .merge ? .merge : .rebase

      switch mode {
      case .ff:
        _ = try git.call(["merge", "--ff-only", target], hooks: hooksEnabled)

      case .merge:
        _ = try git.call(["merge", "--no-edit", target], hooks: hooksEnabled)

      case .rebase:
        _ = try git.call(["rebase", "--no-autostash", target], hooks: hooksEnabled)
      }

    case .continue, .abort:
      guard inProgress() else {
        throw Failure.noOperation
      }

      if exists("rebase-merge") {
        let todo = try String(contentsOfFile: file("rebase-merge/git-rebase-todo"), encoding: .utf8)

        guard
          todo.split(separator: "\n").allSatisfy({ line in

            let fields = line.split(whereSeparator: { $0.isWhitespace })

            return fields.isEmpty || fields[0].hasPrefix("#") || fields[0] == "pick"
          })
        else {
          throw UnsupportedIssue.rebasePlan
        }
      }

      if r.action == .continue, !(try conflicts()).isEmpty {
        throw Failure.gitFailed
      }

      _ = try git.call([exists("MERGE_HEAD") ? "merge" : "rebase", "--" + r.action.rawValue], hooks: hooksEnabled)
    }

    return []
  }
}
