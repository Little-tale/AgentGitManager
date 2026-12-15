import AGMDomain
import AGMService
import XCTest

@testable import AGMCore
@testable import AGMWire

/// XPC 메시지 전달과 저장소별 작업 직렬화를 검증합니다.
final class ServiceTests: XCTestCase {
  #if DEBUG
    /// 같은 주소를 두 앱이 차지하지 않으며 유효한 요청만 기존 처리기로 전달합니다.
    func testDebugListener() throws {
      let path = "/tmp/agm-\(UUID().uuidString).sock"
      let service = Endpoint { request in Response(items: [request.action.rawValue]) }
      let listener = try DebugListener(endpoint: service, path: path)

      defer { withExtendedLifetime(listener) {} }
      XCTAssertThrowsError(try DebugListener(endpoint: service, path: path))

      let request = Request(.projects, project: "")
      XCTAssertEqual(DebugSocket.send(request, path: path).items, ["projects"])
      XCTAssertEqual(DebugSocket.send(request, path: path + "-missing").code, "unavailable")
    }
  #endif

  /// 익명 XPC 연결에서 요청과 응답이 왕복하는지 검사합니다.
  @MainActor func testXPC() async throws {
    let listener = NSXPCListener.anonymous()
    let service = Endpoint { r in Response(items: [r.action.rawValue]) }
    listener.delegate = service
    listener.resume()

    defer {
      listener.invalidate()
      withExtendedLifetime(service) {}
    }

    let endpoint = listener.endpoint
    let response = await Task.detached {
      Wire.send(
        Request(.status, project: "fixture"),
        connection: NSXPCConnection(listenerEndpoint: endpoint))
    }.value

    XCTAssertEqual(response.items, ["status"])
  }

  /// 서비스가 응답하지 않으면 쓰기 요청을 전송하지 않고 연결을 종료합니다.
  @MainActor func testUnavailableBeforeInvocation() async {
    let listener = NSXPCListener.anonymous()
    let service = Endpoint { request in
      XCTAssertEqual(request.action, .status)

      return Response()
    }
    listener.delegate = service
    let endpoint = listener.endpoint

    let failed = await Task.detached {
      Wire.send(
        Request(.push, project: "fixture"),
        connection: NSXPCConnection(listenerEndpoint: endpoint), connectionTimeout: .milliseconds(100))
    }.value

    XCTAssertEqual(failed.code, "unavailable")

    listener.resume()

    defer {
      listener.invalidate()
      withExtendedLifetime(service) {}
    }

    let recovered = await Task.detached {
      Wire.send(
        Request(.status, project: "fixture"),
        connection: NSXPCConnection(listenerEndpoint: endpoint))
    }.value

    XCTAssertTrue(recovered.success)
  }

  /// 준비 확인은 Git 처리기를 호출하지 않으며 응답 없는 연결은 만료됩니다.
  @MainActor func testServiceReadiness() async {
    let listener = NSXPCListener.anonymous()
    let service = Endpoint { _ in
      XCTFail("준비 확인 중 Git 작업이 실행됨")

      return Response(.invalid)
    }
    listener.delegate = service

    defer {
      listener.invalidate()
      withExtendedLifetime(service) {}
    }

    let stalled = await Wire.ready(
      connection: NSXPCConnection(listenerEndpoint: listener.endpoint), timeout: .milliseconds(100))
    XCTAssertFalse(stalled)

    listener.resume()

    let ready = await Wire.ready(
      connection: NSXPCConnection(listenerEndpoint: listener.endpoint), timeout: .seconds(2))
    XCTAssertTrue(ready)
  }

  /// 동일한 프로젝트에 요청이 몰려도 동시에 한 작업만 실행되는지 확인합니다.
  func testGate() async {
    let gate = ProjectGate()
    let id = UUID()
    let counter = Counter()
    await withTaskGroup(of: Void.self) { group in

      for _ in 0..<10 {
        group.addTask {
          await gate.enter(id)
          await counter.begin()
          try? await Task.sleep(for: .milliseconds(5))
          await counter.end()
          await gate.leave(id)
        }
      }
    }

    let peak = await counter.peak
    XCTAssertEqual(peak, 1)
  }
}

/// 동시 실행 수와 최댓값을 격리해 측정합니다.
private actor Counter {
  var peak = 0
  var current = 0

  /// 작업 시작 시 동시 실행 최댓값을 갱신합니다.
  func begin() {
    current += 1
    peak = max(current, peak)
  }

  /// 완료된 작업을 실행 수에서 제외합니다.
  func end() { current -= 1 }
}
