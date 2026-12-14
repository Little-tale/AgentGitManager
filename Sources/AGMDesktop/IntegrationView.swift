import SwiftUI

/// 설치된 CLI 경로와 AI 클라이언트별 MCP 설정 예시를 보여줍니다.
struct IntegrationView: View {
  #if DEBUG
    let directory = Bundle.main.bundleURL.deletingLastPathComponent()
    let cli = "agm-debug"
    let mcp = "agm-mcp-debug"
    let missing = "AgentGitManager 스킴으로 다시 실행해 주세요."
  #else
    var directory: URL {
      ToolLocation.release(
        bundle: Bundle.main.bundleURL,
        home: FileManager.default.homeDirectoryForCurrentUser)
    }

    let cli = "agm"
    let mcp = "agm-mcp"
    let missing = "CLI 설치 필요 · bash Scripts/install.sh"
  #endif

  var body: some View {
    Form {
      #if DEBUG
        Text("개발용 도구는 이 Debug 앱이 실행 중일 때만 연결됩니다.")
      #endif
      let cliPath = directory.appendingPathComponent(cli).path
      let mcpPath = directory.appendingPathComponent(mcp).path
      Text(
        [cliPath, mcpPath].allSatisfy { FileManager.default.isExecutableFile(atPath: $0) }
          ? "CLI · MCP 준비됨" : missing)
      snippet("CLI", cliPath)

      let command = String(decoding: try! JSONEncoder().encode(mcpPath), as: UTF8.self)
        .replacingOccurrences(of: "\\/", with: "/")
      snippet("Codex", "[mcp_servers.agm]\ncommand = " + command)
      snippet("Claude Code", "{\"mcpServers\":{\"agm\":{\"command\":" + command + "}}}")
    }.formStyle(.grouped)
  }

  /// 설정 파일을 수정하지 않고 사용자가 선택한 예시만 클립보드에 복사합니다.
  func snippet(_ label: String, _ text: String) -> some View {
    Section(label) {
      Text(text).font(.system(.body, design: .monospaced)).textSelection(.enabled)
      Button("복사") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
      }
    }
  }
}
