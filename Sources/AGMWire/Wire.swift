import AGMDomain
import Foundation

/// CLI와 MCP가 공유하는 XPC 서비스 이름과 메시지 전송 방식입니다.
public enum Wire {
  #if DEBUG
    public static let name = "io.agentgitmanager.desktop.debug"
  #else
    public static let name = "io.agentgitmanager.desktop"
  #endif

  /// 요청 또는 응답을 JSON 바이트로 인코딩합니다.
  public static func json<T: Encodable>(_ value: T) -> Data {
    (try? JSONEncoder().encode(value)) ?? Data()
  }

  /// 현재 빌드 환경에 해당하는 Mach 서비스로 요청을 보냅니다.
  public static func send(_ request: Request) -> Response {
    #if DEBUG
      DebugSocket.send(request)
    #else
      send(request, connection: NSXPCConnection(machServiceName: name))
    #endif
  }

  /// 같은 위치의 같은 빌드가 실제로 응답할 때만 설정 창을 넘깁니다.
  public static func ready(timeout: Duration) async -> Bool {
    await ready(connection: NSXPCConnection(machServiceName: name), timeout: timeout)
  }

  /// 서비스가 시작되지 않거나 응답하지 않아도 제한 시간 뒤에 연결을 정리합니다.
  static func ready(connection: NSXPCConnection, timeout: Duration) async -> Bool {
    let (answers, result) = AsyncStream<Bool>.makeStream()
    let timer = Task {
      try? await Task.sleep(for: timeout)
      result.finish()
    }

    defer {
      timer.cancel()
      result.finish()
      connection.invalidate()
    }

    connection.remoteObjectInterface = NSXPCInterface(with: AGMEndpoint.self)
    connection.interruptionHandler = { result.finish() }
    connection.invalidationHandler = { result.finish() }
    connection.resume()

    let proxy = connection.remoteObjectProxyWithErrorHandler { _ in result.finish() }
    guard let endpoint = proxy as? AGMEndpoint else {
      return false
    }

    endpoint.checkReady { path, build in
      result.yield(path == Bundle.main.bundlePath && build == Wire.build)
      result.finish()
    }

    var iterator = answers.makeAsyncIterator()

    return await iterator.next() ?? false
  }

  public static var build: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
  }

  /// 지정한 연결로 응답을 기다린 뒤 성공 여부와 관계없이 연결을 해제합니다.
  static func send(_ request: Request, connection: NSXPCConnection) -> Response {
    connection.remoteObjectInterface = NSXPCInterface(with: AGMEndpoint.self)
    connection.resume()

    defer { connection.invalidate() }
    let answer = Answer()
    let proxy =
      connection.remoteObjectProxyWithErrorHandler { _ in answer.finish(nil) } as? AGMEndpoint
    proxy?.invoke(json(request)) { answer.finish($0) }

    return answer.wait()
  }
}

/// Git 요청과 서비스 준비 확인을 구분하는 XPC 인터페이스입니다.
@objc public protocol AGMEndpoint: Sendable {
  /// Git 작업 없이 서비스의 경로와 빌드를 확인합니다.
  func checkReady(reply: @escaping @Sendable (String, String) -> Void)

  /// 직렬화된 Git 요청을 받아 결과 데이터로 응답합니다.
  func invoke(_ data: Data, reply: @escaping @Sendable (Data) -> Void)
}

/// 비동기 XPC 응답을 동기식 클라이언트에 전달합니다.
private final class Answer: @unchecked Sendable {
  let semaphore = DispatchSemaphore(value: 0)
  private let lock = NSLock()
  private var result: Response?

  /// 응답 데이터를 해석하고 대기 중인 호출자를 깨웁니다.
  func finish(_ data: Data?) {
    lock.withLock { result = data.flatMap { try? JSONDecoder().decode(Response.self, from: $0) } }
    semaphore.signal()
  }

  /// 최대 5분간 대기하며 응답을 받지 못하면 unavailable을 반환합니다.
  func wait() -> Response {
    guard semaphore.wait(timeout: .now() + 300) == .success else {
      return Response(.unavailable)
    }

    return lock.withLock { result ?? Response(.unavailable) }
  }
}
