import AGMDomain
import Foundation

/// 명령 출력이나 인증정보를 제외한 Git 요청 한 건의 실행 기록입니다.
struct Activity: Identifiable, Codable {
  let id: UUID
  let time: Date
  let project: String
  let action: Action
  let branch: String?
  let code: String

  /// 실행 중인 앱의 번들 식별자별로 기록 파일을 분리합니다.
  static var storageURL: URL {
    URL.applicationSupportDirectory.appendingPathComponent(
      Bundle.main.bundleIdentifier ?? "AgentGitManager"
    ).appendingPathComponent("events.json")
  }

  /// 보관 기간인 최근 30일에 해당하는 기록만 남깁니다.
  static func recent(_ list: [Activity]) -> [Activity] {
    list.filter { $0.time > Date().addingTimeInterval(-30 * 86400) }
  }

  /// 저장된 기록을 읽고 파일이 없거나 해석할 수 없으면 빈 목록을 반환합니다.
  static func load() -> [Activity] {
    recent((try? JSONDecoder().decode([Activity].self, from: Data(contentsOf: storageURL))) ?? [])
  }

  /// 기록 디렉터리를 준비한 뒤 전체 목록을 원자적으로 교체합니다.
  static func save(_ list: [Activity]) throws {
    try FileManager.default.createDirectory(
      at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(list).write(to: storageURL, options: .atomic)
  }
}
