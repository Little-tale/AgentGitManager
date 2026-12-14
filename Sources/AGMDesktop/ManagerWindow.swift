import SwiftUI

/// 메뉴바에서 선택한 항목과 관리 창의 사이드바 선택을 동기화합니다.
@MainActor @Observable private final class PanelSelection {
  var panel = Panel.projects
}

/// 관리 창 하나만 보관하고 메뉴바의 보조 창에는 포커스를 요청하지 않습니다.
@MainActor public final class ManagerWindow {
  private let selection = PanelSelection()
  private var window: NSWindow?

  /// 첫 열기 요청이 도착할 때까지 실제 창 생성은 미룹니다.
  public init() {}

  /// 이미 열린 창은 재사용하고 최소화했거나 닫은 창은 현재 화면에 복원합니다.
  public func present(_ panel: Panel, model: DesktopModel) {
    selection.panel = panel

    let target = window ?? makeWindow(model: model)
    window = target
    target.title = panel.rawValue

    if target.isMiniaturized {
      target.deminiaturize(nil)
    }

    if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(target.frame) }) {
      target.center()
    }

    NSApp.activate(ignoringOtherApps: true)
    target.makeKeyAndOrderFront(nil)
  }

  /// SwiftUI 관리 화면을 일반 창으로 구성하고 닫은 뒤에도 재사용하도록 설정합니다.
  private func makeWindow(model: DesktopModel) -> NSWindow {
    @Bindable var navigation = selection

    let view = ManagerView(model: model, selection: $navigation.panel)
    let controller = NSHostingController(rootView: view)
    let target = NSWindow(contentViewController: controller)

    target.isReleasedWhenClosed = false
    target.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    target.setContentSize(NSSize(width: 900, height: 560))
    target.center()

    return target
  }
}
