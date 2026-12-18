import AGMDomain
import AppKit
import Foundation

/// 명령 출력이나 인증정보를 제외한 Git 요청 한 건의 실행 기록입니다.
struct Activity: Identifiable, Codable {
  let id: UUID
  let time: Date
  let project: String
  let action: String
  let branch: String?
  let code: String
  let diagnostic: String?
  let version: String?
  let system: String?

  /// 복사 시점에 앱이 업데이트되어도 당시 버전과 작업을 표시합니다.
  init(project: String, action: String, result: Response) {
    id = UUID()
    time = Date()
    self.project = project
    self.action = action
    branch = result.branch
    code = result.code
    diagnostic = result.diagnostic

    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"
    let os = ProcessInfo.processInfo.operatingSystemVersion
    version = "\(ReleaseCheck.current) (\(build))"
    system = "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) · " + ReleaseCheck.architecture
  }

  var summary: String {
    if let diagnostic {
      return code + "\n" + diagnostic
    }

    if code == Failure.unsupported.rawValue {
      return "unsupported · 이전 기록에는 상세 원인이 없습니다. 최신 앱에서 다시 확인하세요."
    }

    return "작업 실패 · " + code
  }

  /// 프로젝트와 브랜치 이름, 사용자 경로 및 원격 주소를 공유 텍스트에서 제외합니다.
  var report: String {
    var lines = [
      "AgentGitManager " + (version ?? "버전 미기록"),
      system ?? "시스템 미기록",
      time.ISO8601Format(),
      action + " · " + code,
    ]

    if let diagnostic {
      lines.append(diagnostic)
    }

    return lines.joined(separator: "\n")
  }

  /// 사용자가 요청한 단일 작업의 진단만 시스템 클립보드에 씁니다.
  @MainActor func copyLog() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(report, forType: .string)
  }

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
