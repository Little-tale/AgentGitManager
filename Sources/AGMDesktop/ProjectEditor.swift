import AGMDomain
import AGMGit
import SwiftUI

/// 서버 지문과 보호 규칙을 확인하고 새 인증정보를 입력하는 편집 화면입니다.
struct ProjectEditor: View {
  @ObservedObject var model: DesktopModel
  @State var project: Project
  @State private var alias = ""
  @State private var keys: [AgentKey] = []
  @State private var loading = false
  @State private var agentMessage = ""
  @State private var password = ""
  @State private var confirmed = false
  @State private var reuse = false
  @State private var rules = ""

  var existing: Bool { model.projects.contains { $0.id == project.id } }

  private var original: Project? { model.projects.first { $0.id == project.id } }

  private var matching: [Account] { model.accounts.filter { $0.matches(project) } }

  private var shared: Bool {
    model.projects.contains {
      $0.accountID == nil && $0.remote.account == project.remote.account && $0.pin == project.pin
    }
  }

  var patterns: [String] {
    rules.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
  }

  var valid: Bool {
    !patterns.isEmpty && patterns.allSatisfy {
      Branch.valid($0.hasSuffix("/*") ? String($0.dropLast(2)) : $0)
    }
  }

  private var needsCheck: Bool {
    guard let original, original.accountID == project.accountID else {
      return true
    }

    if project.accountID != nil {
      return false
    }

    return project.remote.isGitHub ? project.agentFingerprint != original.agentFingerprint : !reuse
  }

  private var ready: Bool {
    guard !project.protectionEnabled || valid else {
      return false
    }

    if let id = project.accountID {
      return matching.contains { $0.id == id }
    }

    guard !project.remote.isHTTPS, !project.pin.isEmpty,
      original?.pin == project.pin || confirmed
    else {
      return false
    }

    if project.remote.isGitHub {
      return !needsCheck || keys.contains { $0.fingerprint == project.agentFingerprint }
    }

    return reuse || !password.isEmpty
  }

  /// SSH Agent 인증을 선택했을 때만 GitHub의 SSH 포트에 연결합니다.
  private func probeHost() async {
    guard project.pin.isEmpty else {
      return
    }

    do {
      let pin = try await Task.detached { [project, transport = model.transport] in
        try transport.fingerprint(project)
      }.value

      guard !Task.isCancelled else {
        return
      }

      project.pin = pin
    } catch {
      if !Task.isCancelled {
        model.message = "SSH 호스트 키 조회에 실패했습니다. 계정 관리에서 GitHub 계정을 추가해 HTTPS를 사용할 수 있습니다."
      }
    }
  }

  /// 기존 선택이 사라져도 다른 키로 전환하지 않고 별칭 편집은 계속 허용합니다.
  private func refreshKeys() async {
    loading = true

    defer { loading = false }

    do {
      keys = try await Task.detached { try AgentKey.available() }.value
      agentMessage = keys.isEmpty ? "사용 가능한 키가 없습니다. ssh-add로 GitHub 키를 추가하세요." : ""
    } catch {
      keys = []
      agentMessage = "SSH Agent 연결을 확인하세요. 앱에서 SSH_AUTH_SOCK에 접근할 수 있어야 합니다."
    }
  }

  private var agentSection: some View {
    Section("GitHub · SSH Agent") {
      Picker("공개 키", selection: $project.agentFingerprint) {
        Text("키 선택").tag(String?.none)

        if let selected = project.agentFingerprint,
          !keys.contains(where: { $0.fingerprint == selected })
        {
          Text("현재 키 · " + selected).tag(Optional(selected))
        }

        ForEach(keys, id: \.fingerprint) { key in
          Text(key.algorithm + " · " + key.fingerprint).tag(Optional(key.fingerprint))
        }
      }.font(.caption.monospaced())

      if !agentMessage.isEmpty {
        Text(agentMessage).foregroundStyle(.secondary)
      } else if let selected = project.agentFingerprint,
        !loading, !keys.contains(where: { $0.fingerprint == selected })
      {
        Text("선택한 키를 ssh-add로 다시 추가하거나 다른 키를 선택하세요.")
      }

      Button(loading ? "키 조회 중…" : "키 새로고침") {
        Task { await refreshKeys() }
      }.disabled(loading)
    }.task { await refreshKeys() }
  }

  var body: some View {
    VStack(spacing: 0) {
      Form {
        Section("프로젝트") {
          TextField("표시 이름", text: $alias, prompt: Text(project.name))
          Text("비우면 폴더명으로 표시합니다. 실제 폴더와 Git 설정은 변경되지 않습니다.")
            .font(.caption).foregroundStyle(.secondary)
        }

        Section("저장소 및 계정") {
          Text(project.path)
          Text(project.remote.url).foregroundStyle(.secondary)
          Picker("계정", selection: $project.accountID) {
            if !project.remote.isHTTPS {
              Text(project.remote.isGitHub ? "SSH Agent" : "프로젝트별 SSH 비밀번호").tag(UUID?.none)
            } else if project.accountID == nil {
              Text("GitHub 계정 필요").tag(UUID?.none)
            }

            ForEach(matching) { account in
              Text(account.login + " · " + account.service + (account.isDefault ? " · 기본" : ""))
                .tag(Optional(account.id))
            }
          }.onChange(of: project.accountID) {
            model.message = ""
            password = ""
            confirmed = false
          }

          if matching.isEmpty {
            Text("계정 관리에서 이 저장소에 맞는 계정을 추가할 수 있습니다.").font(.caption)
          }

          if project.accountID != nil && project.remote.isGitHub {
            Text("GitHub HTTPS로 연결합니다. 저장소의 origin은 유지됩니다.").font(.caption)
          } else if !project.remote.isHTTPS {
            Text(Account.fingerprint(project.pin)).font(.caption.monospaced()).textSelection(.enabled)
              .task { await probeHost() }

            if project.accountID == nil && original?.pin != project.pin && !project.pin.isEmpty {
              Toggle("서버 관리자가 제공한 호스트 키 지문과 일치합니다.", isOn: $confirmed)
            }
          }

          if !project.remote.isGitHub && project.accountID == nil {
            if shared {
              Toggle("저장된 인증정보 사용", isOn: $reuse)
            }

            if !reuse {
              SecureField("SSH 비밀번호", text: $password)

              if shared {
                Text("변경하면 같은 서버와 계정의 프로젝트별 비밀번호에도 적용됩니다.")
              }
            }
          }
        }

        if project.remote.isGitHub && !project.remote.isHTTPS && project.accountID == nil {
          agentSection
        }

        Section("Git 훅") {
          Toggle("이 프로젝트의 Git 훅 실행", isOn: $project.hooksEnabled)
            .toggleStyle(.switch)
          Text("기본 훅과 core.hooksPath(Husky 등)를 지원합니다. 켜면 AI 요청으로도 저장소 스크립트가 내 권한으로 실행됩니다. 신뢰하는 프로젝트에서만 켜세요.")
            .font(.caption).foregroundStyle(.secondary)
        }

        Section("브랜치 보호") {
          Toggle("보호 브랜치 변경 시 macOS 승인 요청", isOn: $project.protectionEnabled)
            .toggleStyle(.switch)
            .onChange(of: project.protectionEnabled) {
              if project.protectionEnabled && !valid {
                rules = project.protected.joined(separator: ", ")
              }
            }

          if project.protectionEnabled {
            TextField("보호 브랜치", text: $rules, prompt: Text("main, release, release/*"))
            Text(valid ? "쉼표로 구분하세요. 목록 밖의 브랜치는 승인 없이 변경할 수 있습니다."
              : "브랜치 이름 또는 release/* 형식의 규칙을 하나 이상 입력하세요.")
              .foregroundStyle(valid ? Color.secondary : Color.red)
          } else {
            Label("끄면 AI 등 같은 사용자 계정의 도구가 모든 브랜치에서 승인 없이 Push, Pull, Merge, Rebase를 실행할 수 있습니다.",
              systemImage: "exclamationmark.triangle")
              .foregroundStyle(.orange)
          }
        }
      }.formStyle(.grouped)

      Divider()
      VStack(alignment: .leading) {
        if !model.message.isEmpty {
          Text(model.message).foregroundStyle(.red).textSelection(.enabled)

          if let failure = model.lastFailure {
            Button("로그 복사") { failure.copyLog() }
          }
        }

        HStack {
          Button("취소") {
            model.draft = nil
            model.message = ""
          }.keyboardShortcut(.cancelAction)

          Spacer()

          if model.busy {
            ProgressView().controlSize(.small)
          }

          Button(existing ? "저장" : "연결 확인 및 등록") {
            project.setAlias(alias)

            if valid {
              project.protected = patterns
            }

            var updated = project

            if updated.accountID != nil && updated.remote.isGitHub {
              updated.agentFingerprint = nil
              updated.pin = ""
            }

            let inline = updated.accountID == nil && !updated.remote.isGitHub && !reuse
            model.save(updated, password: inline ? password : nil, check: needsCheck)
            password = ""
          }.keyboardShortcut(.defaultAction)
            .disabled(!ready)
        }
      }.padding()
    }.frame(width: 620, height: 620).disabled(model.busy)
      .interactiveDismissDisabled(model.busy)
      .onAppear {
        alias = project.displayName
        rules = project.protected.joined(separator: ", ")
        reuse = existing && project.accountID == nil
      }
  }
}
