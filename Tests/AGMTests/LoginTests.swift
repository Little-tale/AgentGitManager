import AGMDomain
import XCTest

@testable import AGMService

/// 테스트의 인증정보는 프로세스 메모리에서만 보관합니다.
private final class FixtureAccounts: LoginStore, @unchecked Sendable {
  private let lock = NSLock()
  private var records = AccountStore()

  /// 인증된 사용자 목록만 반환합니다.
  func accounts() -> [Account] {
    lock.withLock { records.accounts }
  }

  /// 실제 저장소와 같은 중복 및 계정 교체 정책을 검사합니다.
  func saveAccount(_ account: Account, secret: String) throws {
    try lock.withLock { try records.save(account, secret: secret) }
  }

  /// 테스트 사용자에 연결된 모의 인증정보를 반환합니다.
  func secret(_ account: Account) throws -> String {
    try lock.withLock {
      guard let value = records.secrets[account.id] else {
        throw Failure.keychain
      }

      return value
    }
  }
}

/// 모든 요청을 가로채 GitHub의 기기 승인 및 사용자 조회 응답을 재현합니다.
private final class LoginProtocol: URLProtocol, @unchecked Sendable {
  /// 외부 네트워크로 전달되는 요청이 없도록 합니다.
  override class func canInit(with request: URLRequest) -> Bool { true }

  /// 요청의 호스트, 경로, 헤더를 그대로 유지합니다.
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  /// 토큰이 예상한 위치에만 전달됐을 때 테스트 프로필을 반환합니다.
  override func startLoading() {
    guard let url = request.url else {
      client?.urlProtocol(self, didFailWithError: Failure.invalid)
      return
    }

    let data: String
    let auth = request.value(forHTTPHeaderField: "Authorization")

    switch (url.absoluteString, request.httpMethod, auth) {
    case ("https://github.com/login/device/code", "POST", nil):
      data = #"{"device_code":"device","user_code":"example","interval":1,"expires_in":30}"#

    case ("https://github.com/login/oauth/access_token", "POST", nil):
      data = #"{"access_token":"fixture"}"#

    case ("https://api.github.com/user", "GET", "Bearer fixture"):
      data = #"{"id":1234,"login":"sample"}"#

    default:
      client?.urlProtocol(self, didFailWithError: Failure.authentication)
      return
    }

    let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(data.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }

  /// 응답을 동기적으로 완료하므로 해제할 네트워크 연결이 없습니다.
  override func stopLoading() {}
}

/// 토큰 등록과 기기 승인에서 같은 GitHub 사용자만 재인증할 수 있는지 확인합니다.
final class LoginTests: XCTestCase {
  /// 잘못된 토큰을 저장하지 않고 브라우저 승인으로 인증 방식을 교체합니다.
  func testLogin() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [LoginProtocol.self]
    let session = URLSession(configuration: config)
    let store = FixtureAccounts()
    let service = GitHubLogin(vault: store, session: session)

    do {
      try await service.saveToken("rejected", replacing: nil)
      XCTFail("잘못된 토큰이 허용됨")
    } catch {
      XCTAssertTrue(store.accounts().isEmpty)
    }

    try await service.saveToken("fixture", replacing: nil)
    let account = try XCTUnwrap(store.accounts().first)
    XCTAssertEqual(account.login, "sample")
    XCTAssertEqual(account.method, .token)
    try await service.check(account)

    try await service.login(clientID: "fixture", replacing: account.id) { code in
      XCTAssertEqual(code, "example")
    }

    let updated = try XCTUnwrap(store.accounts().first)
    XCTAssertEqual(updated.id, account.id)
    XCTAssertEqual(updated.method, .oauth)
    XCTAssertEqual(updated.githubID, 1234)
  }
}
