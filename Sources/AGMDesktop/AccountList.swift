import AGMDomain
import AGMService
import SwiftUI

/// 새 등록 및 기존 계정 편집을 개별 시트로 구분합니다.
private struct AccountDraft: Identifiable {
  let id = UUID()
  let original: Account?
}

/// 프로필, 인증 방식, 프로토콜, 기본 여부와 관리 메뉴를 한 행에 표시합니다.
struct AccountList: View {
  @ObservedObject var model: DesktopModel
  @State private var editing: AccountDraft?
  @State private var deleting: Account?
  @State private var status: [UUID: String] = [:]

  var body: some View {
    List(model.accounts) { account in
      HStack(spacing: 12) {
        AccountDetails(account: account, status: status[account.id])
        Menu {
          Button("연결 확인") { check(account) }
          Button("편집 및 재인증") {
            editing = AccountDraft(original: account)
          }
          Button("기본 계정으로 설정") {
            update { try model.vault.makeDefault(account) }
          }.disabled(account.isDefault)

          Divider()
          Button("계정 삭제", role: .destructive) { deleting = account }
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
          .accessibilityLabel("계정 관리 메뉴")
      }.padding(.vertical, 7)
    }
    .overlay {
      if model.accounts.isEmpty {
        ContentUnavailableView(
          "등록된 계정이 없습니다", systemImage: "person.crop.circle.badge.plus",
          description: Text("계정 추가에서 GitHub 또는 SSH 계정을 등록하세요."))
      }
    }
    .toolbar {
      Button("계정 추가", systemImage: "plus") {
        editing = AccountDraft(original: nil)
      }.labelStyle(.titleAndIcon)
    }
    .sheet(item: $editing, onDismiss: { status = [:] }) { draft in
      AccountEditor(model: model, original: draft.original)
    }
    .confirmationDialog(
      "이 Mac에서 계정을 삭제할까요? 서버의 토큰은 폐기되지 않습니다.",
      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
      presenting: deleting
    ) { account in
      Button("삭제", role: .destructive) {
        update { try model.vault.deleteAccount(account.id) }
      }
    }
  }

  /// 계정 변경 후 목록을 다시 읽으며 프로젝트에 연결된 계정의 삭제는 거절합니다.
  private func update(_ action: () throws -> Void) {
    do {
      try action()
      model.reload()
    } catch Failure.busy {
      model.message = "프로젝트에서 다른 계정을 선택하거나 등록을 해제한 뒤 삭제하세요."
    } catch {
      model.message = "계정 변경 실패. 키체인 접근을 확인하세요."
    }
  }

  /// GitHub는 사용자 API를, 일반 SSH는 연결된 프로젝트의 읽기 권한을 검사합니다.
  private func check(_ account: Account) {
    let projects = model.projects.filter { $0.accountID == account.id }

    guard account.isGitHub || !projects.isEmpty else {
      status[account.id] = "프로젝트 연결 시 암호 확인"
      return
    }

    status[account.id] = "확인 중…"
    model.busy = true
    Task { [vault = model.vault] in
      defer { model.busy = false }

      do {
        if account.isGitHub {
          try await GitHubLogin(vault: vault).check(account)
        } else {
          try await Task.detached {
            for project in projects {
              try AuthenticatedGit(vault: vault).test(project)
            }
          }.value
        }

        status[account.id] = "연결됨"
      } catch let issue as RepositoryChange {
        let entry = model.recordFailure(issue, action: "계정 연결 확인")
        model.lastFailure = entry
        model.message = entry.summary
        status[account.id] = "연결 실패"
      } catch let issue as UnsupportedIssue {
        let entry = model.recordFailure(issue, action: "계정 연결 확인")
        model.lastFailure = entry
        model.message = entry.summary
        status[account.id] = "연결 실패"
      } catch {
        status[account.id] = "연결 실패"
      }
    }
  }
}

/// 계정마다 동일한 열 위치에 사용자명, 서비스, 인증 방식과 기본 여부를 배치합니다.
struct AccountDetails: View {
  let account: Account
  let status: String?

  var body: some View {
    HStack(spacing: 12) {
      AccountAvatar(account: account)
      VStack(alignment: .leading, spacing: 4) {
        Text(account.login).fontWeight(.medium)
        Text(account.service).foregroundStyle(.secondary)

        if let result = status {
          Text(result).font(.caption)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)

      Text(account.method.rawValue).frame(width: 155, alignment: .leading)
      Text(account.isGitHub ? "HTTPS" : "SSH").frame(width: 70, alignment: .leading)
      Text(account.isDefault ? "기본" : "").frame(width: 44)
    }
  }
}

/// GitHub 사용자 번호로 공개 프로필 이미지를 읽고 오프라인에서는 기본 아이콘을 표시합니다.
private struct AccountAvatar: View {
  let account: Account

  var body: some View {
    let url = account.githubID.flatMap {
      URL(string: "https://avatars.githubusercontent.com/u/\($0)?s=96")
    }

    AsyncImage(url: url) { image in
      image.resizable().scaledToFill()
    } placeholder: {
      Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
    }.frame(width: 46, height: 46).clipShape(Circle())
  }
}
