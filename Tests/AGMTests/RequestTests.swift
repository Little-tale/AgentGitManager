import AGMDomain
import AGMWire
import XCTest

/// 허용 목록 밖의 CLI 입력이 실행 전에 차단되는지 검사합니다.
final class RequestTests: XCTestCase {
  /// 강제 갱신 옵션과 잘못된 참조 및 작업별 인자 조합을 거부해야 합니다.
  func testInvalidFlags() {
    for args in [
      ["push", "--force"], ["push", "--force-with-lease", "abc"], ["merge", "-x"],
      ["rebase", "a..b"], ["pull", "--set-upstream"], ["status", "--exec"],
    ] { XCTAssertThrowsError(try Arguments.parse(args)) }
  }
}
