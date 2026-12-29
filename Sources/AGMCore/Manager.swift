import AGMDomain
import Foundation

/// 저장소별 실행 순서와 보호 브랜치 승인 정책을 적용합니다.
public final class Manager: Sendable {
  private let gate = ProjectGate()
  private let registry: any Registry
  private let transport: any Transport
  private let factory: RepoFactory
  private let approve: Approval

  /// 등록 정보와 원격 전송, 로컬 저장소 생성 및 승인 절차를 주입받습니다.
  public init(
    registry: any Registry, transport: any Transport, factory: @escaping RepoFactory,
    approve: @escaping Approval
  ) {
    self.registry = registry
    self.transport = transport
    self.factory = factory
    self.approve = approve
  }

  /// 표시 이름은 제외하고 ID, 고유 폴더명 또는 가장 가까운 등록 경로로 대상을 찾습니다.
  public static func resolve(_ selector: String, in projects: [Project]) -> Project? {
    let exact = projects.filter { $0.id.uuidString == selector || $0.name == selector }

    if !exact.isEmpty {
      return exact.count == 1 ? exact.first : nil
    }

    let path = URL(fileURLWithPath: selector).resolvingSymlinksInPath().path

    return projects.filter { path == $0.path || path.hasPrefix($0.path + "/") }.max {
      $0.path.count < $1.path.count
    }
  }

  /// 등록된 프로젝트를 찾고 같은 프로젝트의 요청을 순서대로 처리합니다.
  public func run(_ request: Request) async -> Response {
    do {
      try request.validate()

      let projects = try registry.projects()

      if request.action == .projects {
        return Response(
          items: projects.map {
            $0.id.uuidString + " " + $0.path + ($0.enabled ? "" : " (disabled)")
          })
      }

      guard let p = Self.resolve(request.project, in: projects) else {
        throw Failure.unknownProject
      }

      await gate.enter(p.id)

      let result = await execute(request, p)
      await gate.leave(p.id)

      return result
    } catch {
      return Response(error as? Failure ?? .gitFailed)
    }
  }

  /// 승인 전후의 커밋을 대조하고 충돌이 남으면 재개할 브랜치를 기록합니다.
  private func execute(_ r: Request, _ p: Project) async -> Response {
    let repo = factory(p)
    var state: Snapshot?

    do {
      /// 대기 중 등록 정보나 실제 저장소가 바뀌었다면 실행을 중단합니다.
      func verify() throws {
        guard p.enabled else {
          throw Failure.disabled
        }

        guard try registry.projects().contains(p) else {
          throw RepositoryChange.registrationChanged
        }

        try repo.validate(p)
      }

      try verify()

      let finishing = r.action == .continue || r.action == .abort
      let pending = try registry.pending(p.id)

      if finishing && (!repo.inProgress() || pending == nil) {
        throw Failure.noOperation
      }

      if !finishing && r.action.writesBranch && repo.inProgress() {
        throw Failure.busy
      }

      if r.action == .fetch || r.action == .pull {
        try transport.fetch(p)
        try verify()
      }

      let head = try repo.snapshot(r)
      state = head

      if finishing && pending != head.branch {
        throw Failure.changed
      }

      if let lease = r.lease, lease != head.target {
        throw Failure.stale
      }

      if r.action.writesBranch && p.protects(head.branch) {
        guard await approve(p, r, head) else {
          throw Failure.approvalDenied
        }
      }

      try verify()

      guard try repo.snapshot(r) == head else {
        throw Failure.stale
      }

      if r.action == .push {
        try transport.push(p, head: head, lease: r.lease)
      }

      let tracked = [Action.merge, .rebase, .pull].contains(r.action)
      let items: [String]

      do {
        items = try repo.perform(r, head)
      } catch {
        if tracked && repo.inProgress() {
          try registry.remember(head.branch, for: p.id)
        }

        throw error
      }

      if finishing || (tracked && pending != nil) {
        try registry.remember(nil, for: p.id)
      }

      let after = try repo.snapshot(Request(.status, project: p.path))

      return Response(branch: after.branch, sha: after.sha, items: items)
    } catch let change as RepositoryChange {
      return Response(.changed, branch: state?.branch, sha: state?.sha, change: change)
    } catch let issue as UnsupportedIssue {
      return Response(issue: issue, branch: state?.branch, sha: state?.sha)
    } catch {
      let reason = error as? Failure ?? .gitFailed

      if reason == .gitFailed && state != nil && repo.inProgress() {
        return Response(
          .conflict, branch: state?.branch, sha: state?.sha, items: (try? repo.conflicts()) ?? [])
      }

      return Response(reason, branch: state?.branch, sha: state?.sha)
    }
  }
}
