import AGMDomain
import AGMWire
import Foundation

/// 같은 로그인 사용자의 XPC 연결을 받아 요청을 전달합니다.
public final class Endpoint: NSObject, NSXPCListenerDelegate, AGMEndpoint, Sendable {
  private let handler: @Sendable (Request) async -> Response

  /// 디코딩된 요청을 처리할 비동기 함수를 지정합니다.
  public init(handler: @escaping @Sendable (Request) async -> Response) { self.handler = handler }

  /// 다른 사용자 계정의 연결을 거부하고 허용된 연결에만 인터페이스를 공개합니다.
  public func listener(
    _ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection
  ) -> Bool {
    guard connection.effectiveUserIdentifier == getuid() else {
      return false
    }

    connection.exportedInterface = NSXPCInterface(with: AGMEndpoint.self)
    connection.exportedObject = self
    connection.resume()

    return true
  }

  /// 메뉴바 앱의 메인 큐가 준비된 뒤 키체인 조회나 실행 기록 없이 응답합니다.
  public func checkReady(reply: @escaping @Sendable (String, String) -> Void) {
    Task { @MainActor in
      reply(Bundle.main.bundlePath, Wire.build)
    }
  }

  /// 요청 크기와 형식을 검사한 뒤 처리 결과를 JSON으로 회신합니다.
  public func invoke(_ data: Data, reply: @escaping @Sendable (Data) -> Void) {
    guard data.count <= 8192, let request = try? JSONDecoder().decode(Request.self, from: data)
    else {
      reply(Wire.json(Response(.invalid)))

      return
    }

    Task { reply(Wire.json(await handler(request))) }
  }
}
