import Foundation

/// DMG에 동봉한 도구를 우선하고 기존 스크립트 설치에서는 현재 사용자의 홈을 사용합니다.
enum ToolLocation {
  /// 앱이 이동해도 이전 설치나 빌드한 컴퓨터의 절대 경로를 참조하지 않습니다.
  static func release(bundle: URL, home: URL) -> URL {
    let helpers = bundle.appendingPathComponent("Contents/Helpers")

    if FileManager.default.fileExists(atPath: helpers.path) {
      return helpers
    }

    return home.appendingPathComponent("Applications/AgentGitManagerTools")
  }
}
