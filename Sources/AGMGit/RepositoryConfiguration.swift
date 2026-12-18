import AGMDomain

/// 공통 설정과 현재 작업 트리에 실제로 적용되는 설정을 함께 검사합니다.
extension LocalRepository {
  /// Git이 활성화한 설정만 읽으며 별도 설정 파일이 없는 경우도 허용합니다.
  func validateConfiguration() throws {
    let configuration = try git.call([
      "config", "--no-includes", "--show-scope", "--name-only", "--null", "--list",
    ])

    // Git은 범위와 키를 각각 NUL로 구분합니다. 설정 값은 읽지 않습니다.
    var fields = configuration.split(separator: "\0").makeIterator()

    var local: [String] = []
    var worktree: [String] = []

    while let scope = fields.next() {
      guard let field = fields.next() else {
        throw UnsupportedIssue.malformedConfiguration
      }

      // Git 실행기가 직접 지정한 훅 차단 등의 옵션은 저장소 설정이 아닙니다.
      if scope == "command" {
        continue
      }

      let key = field.lowercased()

      // Git 실행기는 훅 허용 여부와 관계없이 core.fsmonitor=false를 강제합니다.
      if key == "core.hookspath" || key == "core.fsmonitor" {
        continue
      }

      if scope == "local", key == "extensions.worktreeconfig" {
        continue
      }

      guard let rule = Self.blockedRule(key, worktree: scope == "worktree") else {
        continue
      }

      if scope == "worktree" {
        if !worktree.contains(rule) {
          worktree.append(rule)
        }
      } else if !local.contains(rule) {
        local.append(rule)
      }
    }

    if !local.isEmpty || !worktree.isEmpty {
      throw UnsupportedIssue.configuration(local: local, worktree: worktree)
    }
  }

  /// 하위 섹션에는 사용자명, 경로, 토큰이 들어갈 수 있어 정해진 규칙 이름만 반환합니다.
  private static func blockedRule(_ key: String, worktree: Bool) -> String? {
    if worktree && key.hasPrefix("remote.origin.") {
      let rule = ["remote.origin.url", "remote.origin.fetch", "remote.origin.pushurl"]
        .first(where: { $0 == key }) ?? "remote.origin.*"

      return rule + " — origin은 공통 저장소 설정에서만 허용합니다."
    }

    if key.hasSuffix(".mergeoptions") {
      return "*.mergeOptions — 브랜치별 병합 옵션은 허용하지 않습니다."
    }

    guard let prefix = restrictedPrefixes.first(where: key.hasPrefix) else {
      return nil
    }

    let known = [
      "include.path", "credential.helper", "diff.external", "merge.tool", "merge.conflictstyle",
      "filter.lfs.clean", "filter.lfs.smudge", "filter.lfs.process", "filter.lfs.required",
      "extensions.objectformat", "extensions.refstorage", "extensions.partialclone",
    ]
    let name = known.first(where: { $0 == key }) ?? (prefix.hasSuffix(".") ? prefix + "*" : prefix)

    switch prefix {
    case "include.", "includeif.":
      return name + " — 외부 설정 파일을 불러올 수 없습니다."

    case "url.", "remote.origin.pushurl":
      return name + " — 등록된 origin과 전송 주소가 달라질 수 있습니다."

    case "filter.":
      return name + " — Git LFS 등 외부 파일 필터를 지원하지 않습니다."

    case "extensions.":
      return name + " — 저장소 확장 중 extensions.worktreeConfig만 지원합니다."

    case "submodule.":
      return name + " — 하위 모듈 설정을 지원하지 않습니다."

    default:
      return name + " — 앱의 Git 실행 정책에서 차단한 설정입니다."
    }
  }

  private static let restrictedPrefixes = [
    "include.", "includeif.", "url.", "filter.", "alias.", "diff.", "merge.", "credential.",
    "submodule.", "protocol.", "gpg.", "core.worktree", "core.sshcommand", "core.gitproxy",
    "core.attributesfile", "core.fsmonitor", "core.hookspath", "remote.origin.pushurl",
    "remote.origin.uploadpack", "remote.origin.receivepack", "extensions.",
  ]
}
