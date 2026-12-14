#if DEBUG
  import Darwin
  import Foundation
  import AGMDomain

  /// 개발 앱과 도구가 같은 사용자 계정에서 요청 한 건을 교환하는 로컬 소켓입니다.
  final class DebugSocket: Sendable {
    let fd: Int32

    static var path: String {
      URL.cachesDirectory.appendingPathComponent(Wire.name + ".sock").path
    }

    /// 응답을 기다리다 상대 프로세스가 종료되어도 SIGPIPE로 앱을 종료하지 않습니다.
    init(_ descriptor: Int32 = socket(AF_UNIX, SOCK_STREAM, 0)) throws {
      guard descriptor >= 0 else {
        throw Failure.unavailable
      }

      fd = descriptor
      var yes: Int32 = 1

      guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4) == 0 else {
        throw Failure.unavailable
      }

      try timeout(5)
    }

    deinit { close(fd) }

    /// 연결 수립 후 요청과 응답의 최대 대기 시간을 구분합니다.
    func timeout(_ seconds: Int) throws {
      var value = timeval(tv_sec: seconds, tv_usec: 0)

      for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
        guard
          setsockopt(fd, SOL_SOCKET, option, &value, socklen_t(MemoryLayout.size(ofValue: value)))
            == 0
        else {
          throw Failure.unavailable
        }
      }
    }

    /// 경로가 잘리는 경우 다른 소켓에 연결하지 않도록 거절합니다.
    func address(_ path: String, _ operation: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32)
      throws
    {
      var addr = sockaddr_un()
      addr.sun_family = sa_family_t(AF_UNIX)
      addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
      let bytes = Array(path.utf8) + [UInt8(0)]

      guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
        throw Failure.invalid
      }

      withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }

      let result = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          operation(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
      }

      if result != 0 {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
      }
    }

    /// 커널이 보고한 상대 프로세스의 사용자 ID를 양쪽에서 확인합니다.
    func verifyPeer() throws {
      var uid: uid_t = 0
      var gid: gid_t = 0

      guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else {
        throw Failure.unavailable
      }
    }

    /// 한 방향의 쓰기를 닫아 메시지 끝을 표시합니다.
    func write(_ data: Data) throws {
      try data.withUnsafeBytes { buffer in

        var offset = 0

        while offset < buffer.count {
          let sent = Darwin.send(
            fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset, 0)

          guard sent > 0 else {
            throw Failure.unavailable
          }

          offset += sent
        }
      }

      shutdown(fd, SHUT_WR)
    }

    /// 상대가 쓰기를 마칠 때까지 읽되 허용된 크기까지만 메모리에 보관합니다.
    func read(limit: Int) throws -> Data {
      var bytes = [UInt8](repeating: 0, count: 8192)
      var data = Data()

      while true {
        let count = recv(fd, &bytes, 8192, 0)

        guard count >= 0, data.count + count <= limit else {
          throw Failure.invalid
        }

        if count == 0 {
          return data
        }

        data.append(contentsOf: bytes.prefix(count))
      }
    }

    /// 실행 중인 개발 앱으로만 전달하며 Release 서비스로 재시도하지 않습니다.
    static func send(_ request: Request, path: String = path) -> Response {
      do {
        let client = try DebugSocket()
        try client.address(path, Darwin.connect)
        try client.verifyPeer()
        try client.timeout(300)
        try client.write(Wire.json(request))

        return try JSONDecoder().decode(Response.self, from: client.read(limit: 16 * 1024 * 1024))
      } catch {
        return Response(.unavailable)
      }
    }
  }
#endif
