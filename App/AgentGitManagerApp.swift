import AGMDesktop
import SwiftUI

/// 메뉴바와 관리 창이 하나의 앱 상태를 공유하는 진입점입니다.
@main struct AgentGitManagerApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

  var body: some Scene {
    MenuBarExtra {
      MenuContent(model: delegate.model, show: delegate.show)
    } label: {
      MenuLabel(model: delegate.model)
    }
  }
}

/// 정식 업데이트를 발견하면 메뉴바 아이콘을 바꿔 사용자에게 알립니다.
private struct MenuLabel: View {
  @ObservedObject var model: DesktopModel

  var body: some View {
    Label(
      "AgentGitManager",
      systemImage: model.newVersion == nil ? "arrow.triangle.branch" : "arrow.down.circle.fill")
  }
}

/// 메뉴가 닫혀도 관리 창과 서비스 모델의 수명을 앱과 동일하게 유지합니다.
@MainActor private final class AppDelegate: NSObject, NSApplicationDelegate {
  let model = DesktopModel()
  private let manager = ManagerWindow()

  /// 개발 실행과 DMG 설치 시에만 관리 창을 열고 이후 로그인에서는 메뉴바에 대기합니다.
  func applicationDidFinishLaunching(_ notification: Notification) {
    #if DEBUG
      show(.projects)
    #else
      if model.bundledService
        && (!model.online || UserDefaults.standard.bool(forKey: "showProjectSetup"))
      {
        UserDefaults.standard.removeObject(forKey: "showProjectSetup")
        show(.projects)
      }
    #endif
  }

  /// Finder에서 메뉴바 앱을 다시 열면 기존 관리 창을 복원합니다.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    show(.projects)

    return true
  }

  /// 메뉴 추적이 끝난 다음 실행 주기에 실제 관리 창을 앞으로 가져옵니다.
  func show(_ panel: Panel) {
    DispatchQueue.main.async { [self] in
      manager.present(panel, model: model)
    }
  }

  /// 관리 창을 닫은 뒤에도 메뉴바와 Git 요청 처리를 유지합니다.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }
}
