import AGMDomain
import AGMGit
import AGMService
import AppKit

/// 프로젝트 선택과 연결 확인, 등록 및 삭제에 필요한 화면 동작을 처리합니다.
extension DesktopModel {
  /// 저장소 작업은 메인 액터 밖에서 실행하고 완료 결과만 화면에 반영합니다.
  func run(
    _ action: String, gitHub: Bool = false, _ job: @escaping @Sendable () throws -> Project?,
    done: @escaping (Project?) -> Void
  ) {
    busy = true
    Task {
      defer { busy = false }

      do {
        done(try await Task.detached(operation: job).value)
      } catch {
        let entry = recordFailure(error, action: action)

        if gitHub && entry.code == Failure.authentication.rawValue {
          message = "GitHub 인증 실패. 계정 관리에서 로그인을 확인하거나 선택한 SSH 키와 저장소 접근 권한을 확인하세요."
        } else {
          lastFailure = entry
          message = entry.summary
        }
      }
    }
  }

  /// 선택한 저장소의 origin을 검사하고 비밀번호를 보내기 전에 호스트 지문을 조회합니다.
  func choose() {
    let picker = NSOpenPanel()
    picker.canChooseFiles = false
    picker.canChooseDirectories = true

    guard picker.runModal() == .OK, let path = picker.url?.resolvingSymlinksInPath().path else {
      return
    }

    run("프로젝트 추가", { [transport] in

      var project = try LocalRepository(path).inspect()

      if !project.remote.isGitHub {
        project.pin = try transport.fingerprint(project)
      }

      return project
    }) { draft in
      guard var project = draft else {
        return
      }

      let matching = self.accounts.filter { $0.matches(project) }
      project.accountID = matching.first(where: { $0.isDefault })?.id ?? matching.first?.id
      self.draft = project
    }
  }

  /// 저장된 인증정보로 원격 저장소의 읽기 권한을 확인합니다.
  func test(_ p: Project) {
    run(
      "프로젝트 연결 확인", gitHub: p.remote.isGitHub,
      { [vault] in
        try AuthenticatedGit(vault: vault).test(p)

        return nil
      }
    ) { _ in self.message = "읽기 전용 연결에 성공했습니다." }
  }

  /// 인증 확인이 필요한 등록과 기존 프로젝트의 정책 변경을 구분합니다.
  func save(_ p: Project, password: String?, check: Bool) {
    run(
      "프로젝트 저장", gitHub: p.remote.isGitHub,
      { [vault] in

        if check {
          try AuthenticatedGit(vault: vault).register(p, password: password)
        } else {
          try vault.updatePolicy(p)
        }

        return nil
      }
    ) { _ in
      self.draft = nil
      self.reload()
    }
  }

  /// 등록을 삭제하고 남은 프로젝트 목록을 다시 읽습니다.
  func remove(_ p: Project) {
    do {
      try vault.delete(p)
      reload()
    } catch {
      message = "키체인에서 삭제하지 못했습니다."
    }
  }
}
