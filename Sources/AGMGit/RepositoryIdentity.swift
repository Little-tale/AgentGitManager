import AGMDomain
import Foundation

/// 같은 시점의 장치 번호와 볼륨 UUID를 구분해 구버전 등록과 새 등록을 검증합니다.
struct RepositoryIdentity: Equatable, Sendable {
  let device: String
  let inode: String
  let volume: UUID?

  var legacy: String { device + ":" + inode }

  var persistent: String {
    guard let volume else {
      return legacy
    }

    return "v2:" + volume.uuidString + ":" + inode
  }

  /// 영구 식별자가 없는 파일 시스템에서만 기존 장치 번호 형식을 사용합니다.
  static func read(_ dir: URL) throws -> Self {
    let attributes = try FileManager.default.attributesOfItem(atPath: dir.path)

    guard let device = attributes[.systemNumber] as? NSNumber,
      let inode = attributes[.systemFileNumber] as? NSNumber
    else {
      throw RepositoryChange.repositoryReplaced
    }

    let uuid = try dir.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString

    return Self(
      device: device.stringValue, inode: inode.stringValue,
      volume: uuid.flatMap(UUID.init(uuidString:)))
  }

  /// 기존 UUID를 확인할 수 없을 때 장치 번호 비교로 신뢰 수준을 낮추지 않습니다.
  func check(_ stored: String, confirmingDevice: Bool = false) throws {
    let parts = stored.split(separator: ":", omittingEmptySubsequences: false)

    if parts.count == 3, parts[0] == "v2" {
      guard let volume else {
        throw RepositoryChange.volumeUnavailable
      }

      guard parts[1] == volume.uuidString else {
        throw RepositoryChange.volumeChanged
      }

      guard parts[2] == inode else {
        throw RepositoryChange.repositoryReplaced
      }

      return
    }

    guard parts.count == 2, Int64(parts[0]) != nil, parts[1] == inode else {
      throw RepositoryChange.repositoryReplaced
    }

    guard parts[0] == device || confirmingDevice else {
      throw RepositoryChange.deviceNumberChanged
    }
  }
}
