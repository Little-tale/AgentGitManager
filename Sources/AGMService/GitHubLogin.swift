import AGMDomain
import Foundation

/// 토큰 및 기기 코드가 다른 주소로 전달되지 않도록 리디렉션을 거부합니다.
private final class DirectConnection: NSObject, URLSessionTaskDelegate {
  /// 최초 요청에 지정한 서버의 응답만 처리합니다.
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

/// GitHub 로그인에서 사용하는 최소한의 계정 저장 인터페이스입니다.
protocol LoginStore: Sendable {
  /// 재인증할 때 기존 기본 계정 설정을 가져옵니다.
  func accounts() throws -> [Account]

  /// 인증된 계정과 토큰을 함께 저장합니다.
  func saveAccount(_ account: Account, secret: String) throws

  /// 연결 확인에만 사용할 토큰을 읽습니다.
  func secret(_ account: Account) throws -> String
}

/// 실제 앱에서는 로그인 결과를 앱 전용 키체인에 저장합니다.
extension Vault: LoginStore {}

/// GitHub 기기 승인과 토큰 검증을 처리하며 UI에는 사용자 코드와 계정 정보만 전달합니다.
public struct GitHubLogin: Sendable {
  /// 브라우저 입력용 코드와 서비스 전용 폴링 코드를 분리합니다.
  private struct Device: Decodable {
    let device_code: String
    let user_code: String
    let expires_in: Int
    let interval: Int
  }

  /// GitHub가 반환한 승인 상태 또는 발급된 토큰을 받습니다.
  private struct Grant: Decodable {
    let access_token: String?
    let error: String?
  }

  /// 사용자 이름이 바뀌어도 동일 계정인지 판별할 수 있는 GitHub 사용자 정보입니다.
  private struct Profile: Decodable {
    let id: Int
    let login: String
  }

  private let vault: any LoginStore
  private let session: URLSession

  /// 쿠키, URL 캐시 및 공유 자격 증명 저장소를 사용하지 않습니다.
  private static let directSession: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = 20

    return URLSession(configuration: config, delegate: DirectConnection(), delegateQueue: nil)
  }()

  /// 앱에서는 고정된 GitHub 엔드포인트에만 직접 연결합니다.
  public init(vault: Vault) {
    self.init(vault: vault, session: Self.directSession)
  }

  /// 격리 테스트에서는 네트워크와 사용자 키체인을 모두 대체합니다.
  init(vault: any LoginStore, session: URLSession) {
    self.vault = vault
    self.session = session
  }

  /// 인증 응답의 본문과 서버 오류 세부 정보는 결과나 로그에 노출하지 않습니다.
  private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
    let (data, response) = try await session.data(for: request)

    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
      throw Failure.authentication
    }

    return try JSONDecoder().decode(T.self, from: data)
  }

  /// 고정된 GitHub 기기 승인 엔드포인트에 JSON 본문으로만 코드를 전송합니다.
  private func post<T: Decodable>(_ endpoint: String, _ fields: [String: String]) async throws -> T
  {
    var request = URLRequest(url: URL(string: "https://github.com/login/" + endpoint)!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(fields)

    return try await send(request)
  }

  /// 사용자가 브라우저에서 승인할 때까지 서버가 지정한 간격과 만료 시간을 지킵니다.
  public func login(
    clientID: String, replacing id: UUID?, show: @MainActor @Sendable (String) -> Void
  ) async throws {
    let device: Device = try await post(
      "device/code",
      [
        "client_id": clientID,
        "scope": "repo",
      ])
    let clock = ContinuousClock()
    let end = clock.now.advanced(by: .seconds(device.expires_in))
    var interval = max(1, device.interval)

    try Task.checkCancellation()
    await show(device.user_code)

    while clock.now < end {
      try await Task.sleep(for: .seconds(interval))

      guard clock.now < end else {
        break
      }

      let grant: Grant = try await post(
        "oauth/access_token",
        [
          "client_id": clientID,
          "device_code": device.device_code,
          "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
        ])

      if let token = grant.access_token {
        try await save(token: token, replacing: id, method: .oauth)

        return
      }

      switch grant.error {
      case "authorization_pending":
        continue

      case "slow_down":
        interval += 5

      default:
        throw Failure.approvalDenied
      }
    }

    throw Failure.authentication
  }

  /// GitHub 사용자 API에서 계정을 확인합니다. 입력된 이름은 신뢰하지 않습니다.
  private func profile(_ token: String) async throws -> Profile {
    guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
      throw Failure.invalid
    }

    var request = URLRequest(url: URL(string: "https://api.github.com/user")!)
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    request.setValue("AgentGitManager", forHTTPHeaderField: "User-Agent")
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

    return try await send(request)
  }

  /// 직접 입력한 토큰도 브라우저 승인과 같은 계정 검사를 거칩니다.
  public func saveToken(_ token: String, replacing id: UUID?) async throws {
    try await save(token: token, replacing: id, method: .token)
  }

  /// 인증된 계정의 사용자 번호와 토큰을 함께 보관합니다.
  private func save(token: String, replacing id: UUID?, method: Account.Method) async throws {
    let user = try await profile(token)
    let old = try vault.accounts().first { $0.id == id }
    let account = Account(
      id: id ?? UUID(), method: method, login: user.login,
      githubID: user.id, isDefault: old?.isDefault ?? false)

    try Task.checkCancellation()
    try vault.saveAccount(account, secret: token)
  }

  /// 저장한 토큰의 유효성과 사용자 번호를 다시 대조합니다.
  public func check(_ account: Account) async throws {
    let user = try await profile(vault.secret(account))

    guard user.id == account.githubID else {
      throw Failure.authentication
    }
  }
}
