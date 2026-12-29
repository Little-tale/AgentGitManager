import AGMDomain
import SwiftUI

/// 서비스 상태와 관리 창 바로가기를 제공하는 메뉴바 콘텐츠입니다.
public struct MenuContent: View {
  @ObservedObject var model: DesktopModel
  private let show: (Panel) -> Void

  /// 메뉴 수명과 독립적인 앱의 창 열기 동작을 전달받습니다.
  public init(model: DesktopModel, show: @escaping (Panel) -> Void) {
    self.model = model
    self.show = show
  }

  public var body: some View {
    #if DEBUG
      Text(model.online ? (model.paused ? "Debug · 일시 중지" : "Debug · 실행 중") : "Debug · 연결 안 됨")
    #else
      Text(model.online ? (model.paused ? "일시 중지" : "실행 중") : "미리보기 · 서비스 설치 필요")
    #endif
    Text("등록 프로젝트 \(model.projects.count)개 · 승인 대기 \(model.pending)건")
    if let version = model.newVersion {
      Button("새 버전 \(version) 설치…") { show(.settings) }
    }

    Divider()
    ForEach(Panel.allCases, id: \.self) { item in
      Button(item.rawValue) {
        show(item)
      }
    }

    Divider()
    Button(model.paused ? "재개" : "일시 중지") { model.paused.toggle() }
    Button("종료") { NSApp.terminate(nil) }.disabled(model.installingUpdate)
  }
}

/// 프로젝트, 인증정보, 기록 및 연동 설정을 탐색하는 관리 창입니다.
public struct ManagerView: View {
  @ObservedObject var model: DesktopModel
  @Binding private var selection: Panel

  /// 메뉴바에서 선택한 화면을 표시하도록 공용 모델을 연결합니다.
  public init(model: DesktopModel, selection: Binding<Panel>) {
    self.model = model
    self._selection = selection
  }

  public var body: some View {
    let failure = model.lastFailure

    NavigationSplitView {
      List(Panel.allCases, id: \.self, selection: $selection) { Text($0.rawValue) }
    } detail: {
      VStack {
        if !model.online {
          #if DEBUG
            Text("다른 개발 앱을 종료한 후 Xcode에서 다시 실행해 주세요.")
          #else
            if model.bundledService {
              ServiceSetup(model: model).padding(.horizontal)
            } else {
              Text("미리보기 모드입니다. 서비스 연결은 설치 후 사용할 수 있습니다.")
            }
          #endif
        }

        switch selection {
        case .credentials:
          AccountList(model: model)
            .disabled(!model.online || model.busy)

        case .projects:
          ProjectList(model: model)
            .disabled(!model.online || model.busy)

        case .history:
          List(model.history) { row in
            HStack(alignment: .top) {
              VStack(alignment: .leading, spacing: 4) {
                Text("\(row.project) · \(row.action) · \(row.branch ?? "—")")
                Text("\(row.time.formatted()) · \(row.code)").foregroundStyle(.secondary)

                if row.diagnostic != nil || row.code == Failure.unsupported.rawValue {
                  Text(row.diagnostic ?? row.summary).font(.callout).textSelection(.enabled)
                }
              }

              Spacer()
              Button("로그 복사") { row.copyLog() }
                .buttonStyle(.bordered)
                .help("프로젝트명과 브랜치명을 제외한 이 작업의 진단만 복사합니다.")
            }.padding(.vertical, 4)
          }

        case .integration:
          IntegrationView()

        case .settings:
          Form {
            Toggle("새 요청 일시 중지", isOn: $model.paused)
            Text("실행 기록 보관 기간: 30일")

            Section("업데이트 · 현재 버전 " + ReleaseCheck.current) {
              #if !DEBUG
                Toggle("실행 시 및 24시간마다 새 버전 확인", isOn: $model.automaticUpdates)
              #endif

              HStack {
                Button(model.checkingUpdate ? "확인 중…" : "업데이트 확인") {
                  Task { await model.checkUpdates() }
                }.disabled(model.checkingUpdate)
                if let version = model.newVersion, model.canInstallUpdate {
                  Button("\(version) 설치 후 재시작") {
                    Task { await model.installUpdate() }
                  }
                  .buttonStyle(.borderedProminent)
                  .disabled(model.checkingUpdate || model.activeRequests > 0 || !model.migrations.isEmpty || model.busy || model.paused)
                }

                Link("GitHub Releases 열기", destination: ReleaseCheck.releases)
              }

              if model.installingUpdate {
                ProgressView().controlSize(.small)
              } else if model.newVersion != nil && model.canInstallUpdate {
                if model.paused {
                  Text("일시 중지를 해제한 뒤 설치하세요.")
                } else if model.activeRequests > 0 || !model.migrations.isEmpty || model.busy {
                  Text("진행 중인 작업이 끝나면 설치할 수 있습니다.")
                }
              }

              if !model.updateStatus.isEmpty {
                Text(model.updateStatus)
              }
            }

            #if !DEBUG
              if model.online && model.bundledService {
                ServiceSetup(model: model)
              }
            #endif
          }.formStyle(.grouped)
        }

        if model.busy {
          ProgressView().controlSize(.small)
        }
      }.navigationTitle(selection.rawValue)
    }
    .disabled(model.installingUpdate)
    .frame(minWidth: 760, minHeight: 460)
    .sheet(item: $model.draft) { p in ProjectEditor(model: model, project: p) }
    .alert(
      failure == nil ? model.message : "작업 실패 · " + (failure?.code ?? ""),
      isPresented: Binding(
        get: { !model.message.isEmpty && model.draft == nil },
        set: { if !$0 { model.message = "" } })
    ) {
      if let failure {
        Button("로그 복사") { failure.copyLog() }
      }

      Button("확인", role: .cancel) {}
    } message: {
      if let failure {
        Text(failure.diagnostic ?? failure.action)
      }
    }
  }
}

/// 프로젝트별 연결 확인, 정책 변경 및 등록 삭제를 제공합니다.
private struct ProjectList: View {
  @ObservedObject var model: DesktopModel
  @State var deleting: Project?

  var body: some View {
    List(model.projects) { p in
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(p.displayName).font(.headline)
          Spacer()
          Label(
            p.protectionEnabled ? "브랜치 보호 켬" : "브랜치 보호 끔",
            systemImage: p.protectionEnabled ? "checkmark.shield" : "shield.slash"
          )
          .font(.caption)
          .foregroundStyle(p.protectionEnabled ? Color.secondary : Color.orange)
          .help(p.protectionEnabled ? p.protected.joined(separator: ", ") : "모든 브랜치에서 승인 생략")
        }

        if let account = model.accounts.first(where: { $0.id == p.accountID }) {
          Label(account.login + " · " + account.service, systemImage: "person.circle")
        } else {
          Text(p.agentFingerprint == nil ? "SSH 비밀번호" : "SSH Agent").foregroundStyle(.secondary)
        }

        Text(p.path).textSelection(.enabled)
        Text(p.remote.url).foregroundStyle(.secondary)

        if model.migrations[p.id] != nil {
          Text("저장소 식별 정보 확인 중…").font(.caption).foregroundStyle(.secondary)
        } else if model.needsConfirmation.contains(p.id) {
          Label("장치 번호가 변경되었습니다. 저장소를 확인하고 다시 연결하세요.",
            systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        } else if p.usesDeviceNumber {
          Text("장치 번호 방식 · 볼륨 UUID가 없으면 재부팅 후 다시 연결해야 할 수 있습니다.")
            .font(.caption).foregroundStyle(.secondary)
        }

        HStack {
          Button("연결 테스트") { model.test(p) }
          if p.usesDeviceNumber {
            Button("다시 연결") { model.reviewIdentity(p) }
          }

          Button("편집") {
            model.message = ""
            model.draft = p
          }

          Button(p.enabled ? "비활성화" : "활성화") {
            var changed = p
            changed.enabled.toggle()
            model.save(changed, password: nil, check: false)
          }

          Button("등록 삭제", role: .destructive) { deleting = p }
        }.buttonStyle(.bordered).disabled(model.migrations[p.id] != nil)
      }.padding(.vertical, 8)
    }.toolbar { Button("프로젝트 추가", systemImage: "plus") { model.choose() } }
      .alert(
        "이 저장소를 다시 신뢰할까요?",
        isPresented: Binding(
          get: { model.reconnect != nil }, set: { if !$0 { model.reconnect = nil } }),
        presenting: model.reconnect
      ) { candidate in
        if let original = model.projects.first(where: { $0.id == candidate.id }) {
          Button("확인 후 다시 연결") { model.confirmIdentity(original, candidate: candidate) }
        }

        Button("취소", role: .cancel) {}
      } message: { candidate in
        Text("""
          장치 번호가 바뀌었습니다. 이전 볼륨의 UUID가 없어 같은 디스크인지 확인할 수 없습니다.
          신뢰하는 저장소인지 확인하세요. 기존 계정과 훅 설정이 유지됩니다.

          \(candidate.displayName)
          \(candidate.path)
          \(candidate.remote.url)
          """)
      }
      .confirmationDialog(
        "프로젝트 등록을 삭제할까요? 계정 관리에 등록한 계정은 유지됩니다.",
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { p in Button("삭제", role: .destructive) { model.remove(p) } }
  }
}
