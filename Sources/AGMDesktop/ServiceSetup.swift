#if !DEBUG
  import AGMWire
  import ServiceManagement
  import SwiftUI

  /// DMG 앱이 포함한 사용자 LaunchAgent를 명시적인 선택으로 등록하거나 해제합니다.
  struct ServiceSetup: View {
    @ObservedObject var model: DesktopModel
    @State private var status: SMAppService.Status = .notRegistered
    @State private var checking = false
    @State private var failed = false
    @State private var removing = false

    private let previous = SMAppService.agent(plistName: Wire.name + ".plist")

    private var distribution: Bool {
      let manifest = Bundle.main.bundleURL.appendingPathComponent(
        "Contents/Library/LaunchAgents/" + Wire.name + ".agent.plist")

      return FileManager.default.fileExists(atPath: manifest.path)
    }

    private var service: SMAppService {
      distribution ? .agent(plistName: Wire.name + ".agent.plist") : previous
    }

    private var installed: Bool {
      let parent = Bundle.main.bundleURL.deletingLastPathComponent().standardizedFileURL
      let home = FileManager.default.homeDirectoryForCurrentUser

      return ["/Applications", home.appendingPathComponent("Applications").path].contains(
        parent.path)
    }

    private var legacy: Bool {
      let home = FileManager.default.homeDirectoryForCurrentUser
      let file = home.appendingPathComponent("Library/LaunchAgents/" + Wire.name + ".plist")

      return FileManager.default.fileExists(atPath: file.path)
    }

    var body: some View {
      Group {
        if model.online {
          Button("로그인 서비스 해제 및 종료", role: .destructive) { removing = true }
            .confirmationDialog("자동 실행과 CLI · MCP 연결을 해제할까요?", isPresented: $removing) {
              Button("서비스 해제", role: .destructive) {
                do {
                  try service.unregister()
                  NSApp.terminate(nil)
                } catch {
                  model.message = "서비스를 해제하지 못했습니다. 시스템 설정의 로그인 항목을 확인하세요."
                }
              }
            }
        } else if !installed {
          Text("앱을 응용 프로그램 폴더로 복사한 뒤 복사한 앱을 실행하세요.")
        } else if legacy {
          Text("기존 스크립트 설치가 있습니다. README의 이전 설치 제거 절차를 먼저 진행하세요.")
        } else if checking {
          ProgressView("로그인 서비스 응답을 확인하고 있습니다…")
        } else if status == .requiresApproval {
          Text("시스템 설정 → 일반 → 로그인 항목에서 백그라운드 실행을 허용한 뒤 돌아오세요.")
          Button("로그인 항목 열기") {
            SMAppService.openSystemSettingsLoginItems()
          }
        } else if failed {
          Text("로그인 서비스에 연결하지 못했습니다. 진행 중인 Git 작업이 없을 때 서비스를 복구하세요.")
          Button("로그인 서비스 복구") { start(repair: true) }
        } else {
          Text("로그인할 때 메뉴바 앱을 실행하고 이 Mac의 같은 사용자로 실행한 도구에 Git 작업을 허용합니다.")
          Button(status == .enabled ? "서비스 연결 확인" : "로그인 서비스 시작") {
            start(repair: false)
          }.buttonStyle(.borderedProminent)
        }
      }
      .onAppear { refresh() }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
        refresh()
      }
    }

    /// 시스템 설정에서 돌아오거나 이미 등록한 앱을 열면 연결부터 확인합니다.
    private func refresh() {
      guard !model.online, installed, !legacy, !checking else {
        return
      }

      status = service.status

      guard !failed, status == .enabled else {
        return
      }

      let parent = model.takeUpdateParent()
      start(repair: parent != nil, waitingFor: parent)
    }

    /// 기존 작업은 명시적 복구 또는 배포판 이전 시에만 해제합니다.
    private func start(repair: Bool, waitingFor parent: pid_t? = nil) {
      guard !checking else {
        return
      }

      checking = true
      failed = false

      Task { @MainActor in
        defer {
          status = service.status
          checking = false
        }

        do {
          if let parent {
            for _ in 0..<50 {
              guard let old = NSRunningApplication(processIdentifier: parent),
                old.bundleIdentifier == Bundle.main.bundleIdentifier, !old.isTerminated
              else {
                break
              }

              try await Task.sleep(for: .milliseconds(100))
            }

            if let old = NSRunningApplication(processIdentifier: parent),
              old.bundleIdentifier == Bundle.main.bundleIdentifier, !old.isTerminated
            {
              failed = true
              model.message = "이전 앱이 아직 실행 중입니다. 종료한 뒤 로그인 서비스를 복구하세요."

              return
            }

            guard service.status == .enabled else {
              return
            }
          }

          if repair && service.status == .enabled {
            try await service.unregister()
          }

          UserDefaults.standard.set(true, forKey: "showProjectSetup")

          if service.status != .enabled && service.status != .requiresApproval {
            if distribution && (previous.status == .enabled || previous.status == .requiresApproval) {
              try await previous.unregister()
            }

            try service.register()
          }

          guard service.status == .enabled else {
            if service.status != .requiresApproval {
              failed = true
              UserDefaults.standard.removeObject(forKey: "showProjectSetup")
            }

            return
          }

          guard await Wire.ready(timeout: .seconds(12)) else {
            failed = true
            UserDefaults.standard.removeObject(forKey: "showProjectSetup")

            return
          }

          NSApp.terminate(nil)
        } catch {
          if service.status != .requiresApproval {
            UserDefaults.standard.removeObject(forKey: "showProjectSetup")
            failed = true
            model.message = "로그인 서비스를 설정하지 못했습니다. " + error.localizedDescription
          }
        }
      }
    }
  }
#endif
