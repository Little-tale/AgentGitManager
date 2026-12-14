import AGMDomain
import CSSH
import CryptoKit
import Foundation

/// SSH Agent에서 읽은 공개 키입니다. 프로젝트에는 SHA256 지문만 저장합니다.
public struct AgentKey: Sendable {
  public let fingerprint: String
  public let algorithm: String
  private let blob: Data

  /// OpenSSH의 공개 키 목록에서 서명할 수 있는 일반 키만 반환합니다.
  public static func available() throws -> [AgentKey] {
    var reply = try AgentPacket.request(Data([11]), expecting: 12)
    let count = try reply.number()
    var keys: [AgentKey] = []

    for _ in 0..<count {
      let blob = try reply.field()
      _ = try reply.field()

      var key = AgentPacket(bytes: blob)
      let algorithm = String(decoding: try key.field(), as: UTF8.self)

      guard
        [
          "ssh-ed25519", "ssh-rsa", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384",
          "ecdsa-sha2-nistp521",
        ].contains(algorithm)
      else {
        continue
      }

      let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
      let fingerprint = "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
      keys.append(AgentKey(fingerprint: fingerprint, algorithm: algorithm, blob: blob))
    }

    return keys
  }

  /// 동기 전송이 끝날 때까지 공개 키와 서명 콜백의 메모리를 유지합니다.
  func withIdentity(_ body: (UnsafePointer<agm_identity>) -> Int32) -> Int32 {
    withUnsafePointer(to: self) { key in
      blob.withUnsafeBytes { bytes in
        var identity = agm_identity(
          blob: bytes.bindMemory(to: UInt8.self).baseAddress, length: bytes.count,
          sign: { context, output, length, input, count in
            guard let context, let output, let length, let input else {
              return -1
            }

            let key = context.assumingMemoryBound(to: AgentKey.self).pointee

            guard let signature = try? key.sign(Data(bytes: input, count: count)),
              let buffer = malloc(signature.count)
            else {
              return -1
            }

            // libssh2는 기본 할당자로 받은 서명 버퍼를 직접 해제합니다.
            let bytes = buffer.assumingMemoryBound(to: UInt8.self)
            signature.copyBytes(to: bytes, count: signature.count)
            output.pointee = bytes
            length.pointee = signature.count

            return 0
          }, context: UnsafeMutableRawPointer(mutating: key))

        return body(&identity)
      }
    }
  }

  /// SSH 사용자 인증 패킷의 키와 협상된 알고리즘을 확인하고 Agent에 서명을 요청합니다.
  private func sign(_ challenge: Data) throws -> Data {
    var packet = AgentPacket(bytes: challenge)
    _ = try packet.field()

    guard packet.bytes.popFirst() == 50 else {
      throw Failure.authentication
    }

    _ = try packet.field()

    guard try packet.field() == Data("ssh-connection".utf8),
      try packet.field() == Data("publickey".utf8), packet.bytes.popFirst() == 1
    else {
      throw Failure.authentication
    }

    let method = try packet.field()

    guard try packet.field() == blob, packet.bytes.isEmpty else {
      throw Failure.authentication
    }

    let flags: UInt32

    switch String(decoding: method, as: UTF8.self) {
    case "rsa-sha2-512" where algorithm == "ssh-rsa":
      flags = 4

    case "rsa-sha2-256" where algorithm == "ssh-rsa":
      flags = 2

    case algorithm where algorithm != "ssh-rsa":
      flags = 0

    default:
      throw Failure.authentication
    }

    var request = Data([13])

    for field in [blob, challenge] {
      request.append(contentsOf: withUnsafeBytes(of: UInt32(field.count).bigEndian, Array.init))
      request.append(field)
    }

    request.append(contentsOf: withUnsafeBytes(of: flags.bigEndian, Array.init))
    var reply = try AgentPacket.request(request, expecting: 14)
    var signed = AgentPacket(bytes: try reply.field())

    guard try signed.field() == method else {
      throw Failure.authentication
    }

    let signature = try signed.field()

    guard !signature.isEmpty, signed.bytes.isEmpty, reply.bytes.isEmpty else {
      throw Failure.authentication
    }

    return signature
  }
}

/// SSH Agent 메시지의 길이와 응답 종류를 확인하며 필드를 순서대로 소비합니다.
private struct AgentPacket {
  var bytes: Data

  /// 한 번의 요청에 대응하는 메시지만 받아 읽기 버퍼로 감쌉니다.
  static func request(_ payload: Data, expecting type: UInt8) throws -> Self {
    var output: UnsafeMutablePointer<UInt8>?
    var length = 0
    let rc = payload.withUnsafeBytes {
      agm_agent_request($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &output, &length)
    }

    guard rc == 0, let output else {
      throw Failure.authentication
    }

    var bytes = Data(bytesNoCopy: output, count: length, deallocator: .free)

    guard bytes.popFirst() == type else {
      throw Failure.authentication
    }

    return Self(bytes: bytes)
  }

  /// 네트워크 바이트 순서의 32비트 길이를 읽습니다.
  mutating func number() throws -> Int {
    guard bytes.count >= 4 else {
      throw Failure.authentication
    }

    let value = bytes.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
    bytes.removeFirst(4)

    return value
  }

  /// 선언된 길이가 남은 버퍼보다 크면 응답을 거부합니다.
  mutating func field() throws -> Data {
    let count = try number()

    guard count <= bytes.count else {
      throw Failure.authentication
    }

    let value = bytes.prefix(count)
    bytes.removeFirst(count)

    return value
  }
}
