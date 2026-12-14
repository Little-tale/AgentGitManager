#if DEBUG
  import AGMDomain
  import Darwin
  import Foundation

  /// Xcode에서 실행한 앱이 설치 없이 기존 요청 처리기를 사용할 수 있도록 연결합니다.
  public final class DebugListener {
    private let source: DispatchSourceRead

    /// 기존 앱이 실행 중이면 주소를 빼앗지 않고, 강제 종료로 남은 소켓만 교체합니다.
    public init(endpoint: any AGMEndpoint, path: String? = nil) throws {
      let path = path ?? DebugSocket.path
      let server = try DebugSocket()

      do { try server.address(path, Darwin.bind) } catch POSIXError.EADDRINUSE {
        var info = stat()

        guard lstat(path, &info) == 0, info.st_uid == geteuid(),
          info.st_mode & S_IFMT == S_IFSOCK
        else {
          throw Failure.unavailable
        }

        let probe = try DebugSocket()

        do {
          try probe.address(path, Darwin.connect)

          throw Failure.busy
        } catch POSIXError.ECONNREFUSED {
          guard unlink(path) == 0 else {
            throw Failure.unavailable
          }

          try server.address(path, Darwin.bind)
        }
      }

      guard chmod(path, 0o600) == 0, listen(server.fd, 16) == 0,
        fcntl(server.fd, F_SETFL, O_NONBLOCK) == 0
      else {
        throw Failure.unavailable
      }

      source = DispatchSource.makeReadSource(
        fileDescriptor: server.fd, queue: DispatchQueue(label: Wire.name))
      source.setEventHandler {
        let fd = accept(server.fd, nil, nil)

        guard fd >= 0 else {
          return
        }

        DispatchQueue.global().async {
          guard let peer = try? DebugSocket(fd), fcntl(fd, F_SETFL, 0) == 0,
            (try? peer.verifyPeer()) != nil,
            let data = try? peer.read(limit: 8192), !data.isEmpty
          else {
            return
          }

          endpoint.invoke(data) { reply in
            DispatchQueue.global().async { try? peer.write(reply) }
          }
        }
      }

      source.setCancelHandler { withExtendedLifetime(server) { _ = unlink(path) } }
      source.resume()
    }

    deinit { source.cancel() }
  }
#endif
