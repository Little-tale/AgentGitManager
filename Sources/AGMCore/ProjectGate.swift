import Foundation

/// 프로젝트별로 독립적인 선입선출 대기열을 관리합니다.
actor ProjectGate {
  private var queues: [UUID: [CheckedContinuation<Void, Never>]] = [:]

  /// 같은 프로젝트에 실행 중인 작업이 있으면 차례를 기다립니다.
  func enter(_ id: UUID) async {
    if queues[id] == nil {
      queues[id] = []

      return
    }

    await withCheckedContinuation { queues[id]!.append($0) }
  }

  /// 다음 요청 하나를 깨우고 대기자가 없으면 대기열을 제거합니다.
  func leave(_ id: UUID) {
    if queues[id]?.isEmpty == false {
      queues[id]!.removeFirst().resume()
    } else {
      queues[id] = nil
    }
  }
}
