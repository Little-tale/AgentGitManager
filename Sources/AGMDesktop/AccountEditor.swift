import AGMDomain
import AGMService
import SwiftUI

/// 프로젝트와 독립적으로 GitHub 로그인 또는 서버 지문에 연결한 SSH 계정을 등록합니다.
struct AccountEditor: View {
  @ObservedObject var model: DesktopModel
  let original: Account?
  @Environment(\.dismiss) private var dismiss
  @AppStorage("githubOAuthClientID") private var clientID = ""
  @State private var method = Account.Method.token
  @State private var secret = ""
  @State private var login = ""
  @State private var server = ""
  @State private var verified: Account?
  @State private var confirmed = false
  @State private var code = ""
  @State private var errorMessage = ""
  @State private var failure: Activity?
  @State private var job: Task<Void, Never>?

  private var ready: Bool {
    switch method {
    case .token:
      return !secret.isEmpty

    case .oauth:
      return !clientID.isEmpty

    case .password:
      return verified == nil ? !login.isEmpty && !server.isEmpty : confirmed && !secret.isEmpty
    }
  }

  private var title: String {
    switch method {
    case .oauth:
      return "GitHub에서 로그인"

    case .password where verified == nil:
      return "호스트 키 조회"

    default:
      return original == nil ? "계정 추가" : "저장"
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      Form {
        Section(original.map { $0.login + " · 계정 편집" } ?? "계정 추가") {
          Picker(
            "서비스",
            selection: Binding(
              get: { method != .password },
              set: { method = $0 ? .token : .password }
            )
          ) {
            Text("GitHub").tag(true)
            Text("SSH 서버").tag(false)
          }.disabled(original != nil)

          if method == .password {
            sshFields
          } else {
            Picker("인증 방식", selection: $method) {
              Text(Account.Method.token.rawValue).tag(Account.Method.token)
              Text("OAuth · 브라우저 로그인").tag(Account.Method.oauth)
            }
            Text("프로토콜   HTTPS").foregroundStyle(.secondary)

            if method == .token {
              SecureField("Personal Access Token", text: $secret)
              Text("토큰으로 사용자명을 확인합니다. 대상 저장소의 Contents 읽기 권한이 필요하며 Push에는 쓰기 권한도 필요합니다.")
              Link(
                "GitHub에서 토큰 만들기",
                destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
            } else {
              TextField("OAuth App Client ID", text: $clientID)
              Text(
                "최초 한 번 Device Flow를 켠 OAuth App의 공개 Client ID를 입력하세요. 비공개 저장소를 포함하는 repo 권한을 요청합니다."
              )
              Link(
                "GitHub OAuth Apps 설정",
                destination: URL(string: "https://github.com/settings/developers")!)
            }
          }
        }.disabled(job != nil)

        if !code.isEmpty {
          Section("브라우저에서 아래 코드를 입력하고 GitHub 계정을 확인하세요.") {
            Text(code).font(.title.monospaced()).textSelection(.enabled)
            Link("GitHub 인증 페이지 열기", destination: URL(string: "https://github.com/login/device")!)
          }
        }

        if !errorMessage.isEmpty {
          Text(errorMessage).foregroundStyle(.red)

          if let failure {
            Button("로그 복사") { failure.copyLog() }
          }
        }
      }.formStyle(.grouped)

      Divider()
      HStack {
        Button("취소") {
          job?.cancel()
          dismiss()
        }.keyboardShortcut(.cancelAction)
        Spacer()

        if job != nil {
          ProgressView().controlSize(.small)
        }

        Button(title) { submit() }.keyboardShortcut(.defaultAction)
          .disabled(job != nil || !ready)
      }.padding()
    }.frame(width: 550, height: 460)
      .interactiveDismissDisabled(job != nil)
      .onChange(of: method) {
        secret = ""
        errorMessage = ""
        code = ""
      }
      .onAppear {
        if let original {
          method = original.method
          login = original.login
          server = original.server
          verified = original
          confirmed = true
        }
      }
  }

  private var sshFields: some View {
    Group {
      TextField("서버", text: $server, prompt: Text("git.example.com:22"))
        .disabled(verified != nil)
      TextField("사용자명", text: $login).disabled(verified != nil)

      if let verified {
        Text(verified.hostFingerprint).font(.caption.monospaced()).textSelection(.enabled)

        if original == nil {
          Toggle("서버 관리자가 제공한 호스트 키와 일치합니다.", isOn: $confirmed)
          Button("서버 다시 입력") {
            self.verified = nil
            confirmed = false
            secret = ""
          }
        }

        SecureField("SSH 비밀번호", text: $secret)
        Text("연결된 프로젝트가 없으면 첫 프로젝트 등록 시 비밀번호를 확인합니다.")
      }
    }
  }

  /// 인증 도중 취소하면 폴링을 중단하고 민감한 응답은 화면에 표시하지 않습니다.
  private func submit() {
    errorMessage = ""
    failure = nil
    job = Task { [vault = model.vault, password = secret, target = verified, login, server] in
      defer {
        job = nil
        code = ""
      }

      do {
        switch method {
        case .token:
          try await GitHubLogin(vault: vault).saveToken(password, replacing: original?.id)

        case .oauth:
          try await GitHubLogin(vault: vault).login(clientID: clientID, replacing: original?.id) {
            value in
            code = value
            NSWorkspace.shared.open(URL(string: "https://github.com/login/device")!)
          }

        case .password:
          let git = AuthenticatedGit(vault: vault)

          guard let target else {
            verified = try await Task.detached { try git.probe(login: login, server: server) }.value

            return
          }

          try await git.saveSSH(target, password: password)
        }

        secret = ""
        model.reload()
        dismiss()
      } catch let issue as RepositoryChange {
        let entry = model.recordFailure(issue, action: "계정 저장")
        failure = entry
        errorMessage = entry.summary
      } catch let issue as UnsupportedIssue {
        let entry = model.recordFailure(issue, action: "계정 저장")
        failure = entry
        errorMessage = entry.summary
      } catch Failure.changed {
        errorMessage = "이미 등록된 계정이거나 편집 중인 계정과 다른 사용자입니다."
      } catch Failure.keychain {
        errorMessage = "계정을 저장할 수 없습니다. 키체인 접근을 확인하세요."
      } catch {
        errorMessage =
          method == .password
          ? "서버, 사용자명, 암호와 연결 상태를 확인하세요." : "GitHub 인증에 실패했습니다. 토큰 또는 OAuth 설정과 승인 상태를 확인하세요."
      }
    }
  }
}
