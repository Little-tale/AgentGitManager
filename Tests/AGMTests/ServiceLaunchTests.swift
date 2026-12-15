import AGMWire
import XCTest

@testable import AGMDesktop

/// 구버전 업데이트 환경과 실제 launchd 서비스의 실행 경로를 검증합니다.
final class ServiceLaunchTests: XCTestCase {
  /// 0.1.4에서 실행 플래그가 상속돼도 새 앱이 XPC 리스너를 열지 않습니다.
  func testInheritedAgentEnvironment() {
    let inherited = [
      "AGM_LAUNCHED": "1",
      "AGM_UPDATE_PARENT": "81874",
      "XPC_SERVICE_NAME": "application." + Wire.name + ".123",
    ]
    XCTAssertEqual(ServiceLaunch(environment: inherited), .update(81874))

    let agent = [
      "AGM_LAUNCHED": "1",
      "XPC_SERVICE_NAME": Wire.name + ".agent",
    ]
    var restarted = agent
    restarted.merge(ServiceLaunch.restartEnvironment(parent: 42)) { _, new in new }

    XCTAssertEqual(restarted["AGM_LAUNCHED"], "0")
    XCTAssertEqual(ServiceLaunch(environment: restarted), .update(42))
    XCTAssertEqual(ServiceLaunch(environment: agent), .agent)
  }

  /// 직접 실행과 잘못된 부모 PID는 로그인 서비스로 오인하지 않습니다.
  func testServiceLabels() {
    XCTAssertEqual(ServiceLaunch(environment: [:]), .setup)
    XCTAssertEqual(ServiceLaunch(environment: ["AGM_LAUNCHED": "1"]), .setup)

    var environment = [
      "AGM_LAUNCHED": "1",
      "XPC_SERVICE_NAME": Wire.name,
    ]
    XCTAssertEqual(ServiceLaunch(environment: environment), .agent)

    environment["XPC_SERVICE_NAME"] = "application." + Wire.name
    XCTAssertEqual(ServiceLaunch(environment: environment), .setup)

    environment["AGM_UPDATE_PARENT"] = "-1"
    XCTAssertEqual(ServiceLaunch(environment: environment), .setup)
  }
}
