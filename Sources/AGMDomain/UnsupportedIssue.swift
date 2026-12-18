/// 저장소 원문 대신 앱에 정의한 검사 항목과 조치 안내를 전달합니다.
public enum UnsupportedIssue: Error, Sendable {
  case configuration(local: [String], worktree: [String])
  case malformedConfiguration
  case repositoryRoot
  case rebasePlan

  /// 설정 값, 경로, 명령 원문을 포함하지 않는 사용자용 설명입니다.
  public var explanation: String {
    switch self {
    case let .configuration(local, worktree):
      var lines = ["다음 Git 설정은 지원하지 않습니다."]

      if !local.isEmpty {
        lines += ["저장소(local)"] + local
      }

      if !worktree.isEmpty {
        lines += ["작업 트리(worktree)"] + worktree
      }

      return lines.joined(separator: "\n")

    case .malformedConfiguration:
      return "Git 설정 목록에서 범위와 설정 이름을 짝지을 수 없습니다."

    case .repositoryRoot:
      return "선택한 폴더가 Git이 보고한 작업 트리의 최상위 폴더와 다릅니다."

    case .rebasePlan:
      return "진행 중인 리베이스에 pick 이외의 명령이 있습니다. 원래 사용한 Git 도구에서 마무리하세요."
    }
  }
}
