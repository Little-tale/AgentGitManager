import AGMWire
import Foundation

/// 업데이트로 연 설정 앱과 launchd가 실행한 실제 XPC 서비스를 구분합니다.
enum ServiceLaunch: Equatable {
  case setup
  case update(pid_t)
  case agent

  /// 이전 배포판이 서비스 환경 변수를 그대로 물려줬어도 업데이트 인계를 우선합니다.
  init(environment: [String: String]) {
    if let value = environment["AGM_UPDATE_PARENT"] {
      guard let parent = pid_t(value), parent > 1 else {
        self = .setup

        return
      }

      self = .update(parent)

      return
    }

    let label = environment["XPC_SERVICE_NAME"]

    guard environment["AGM_LAUNCHED"] == "1",
      label == Wire.name + ".agent" || label == Wire.name
    else {
      self = .setup

      return
    }

    self = .agent
  }

  /// 새 설정 앱이 부모의 리스너를 열지 않도록 서비스 플래그를 명시적으로 덮어씁니다.
  static func restartEnvironment(parent: pid_t) -> [String: String] {
    [
      "AGM_LAUNCHED": "0",
      "AGM_UPDATE_PARENT": String(parent),
    ]
  }
}
