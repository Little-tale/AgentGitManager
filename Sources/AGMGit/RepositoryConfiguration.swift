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

    while let scope = fields.next() {
      guard let field = fields.next() else {
        throw Failure.unsupported
      }

      // Git 실행기가 직접 지정한 훅 차단 등의 옵션은 저장소 설정이 아닙니다.
      if scope == "command" {
        continue
      }

      let key = field.lowercased()

      if key == "core.hookspath" {
        continue
      }

      if scope == "local", key == "extensions.worktreeconfig" {
        continue
      }

      // 인증 대상과 Git이 사용하는 원격 주소가 달라지지 않도록 합니다.
      if scope == "worktree", key.hasPrefix("remote.origin.") {
        throw Failure.unsupported
      }

      if key.hasSuffix(".mergeoptions") || Self.restrictedPrefixes.contains(where: key.hasPrefix) {
        throw Failure.unsupported
      }
    }
  }

  private static let restrictedPrefixes = [
    "include.", "includeif.", "url.", "filter.", "alias.", "diff.", "merge.", "credential.",
    "submodule.", "protocol.", "gpg.", "core.worktree", "core.sshcommand", "core.gitproxy",
    "core.attributesfile", "core.fsmonitor", "core.hookspath", "remote.origin.pushurl",
    "remote.origin.uploadpack", "remote.origin.receivepack", "extensions.",
  ]
}
