import AGMWire
import AppKit
import Foundation
import ServiceManagement

/// 공개 저장소의 정식 릴리스에서 현재 Mac용으로 게시된 DMG만 식별합니다.
struct ReleaseCheck: Decodable, Sendable {
  /// 릴리스 파일명만 읽으며 서버가 제공한 임의의 URL은 열지 않습니다.
  struct Asset: Decodable, Sendable {
    let name: String
  }

  let tag_name: String
  let draft: Bool
  let prerelease: Bool
  let assets: [Asset]

  static let current =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
  static let releases = URL(string: "https://github.com/Little-tale/AgentGitManager/releases")!

  #if arch(arm64)
    static let architecture = "arm64"
  #else
    static let architecture = "x86_64"
  #endif

  /// 숫자 세 자리 버전을 비교해 로컬 이미지와 공증 전 이미지를 제외합니다.
  func update(from current: String, architecture: String) -> String? {
    let version = tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name

    guard !draft, !prerelease,
      version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+\z"#, options: .regularExpression) != nil,
      version.compare(current, options: .numeric) == .orderedDescending,
      assets.contains(where: { $0.name == "AgentGitManager-\(version)-\(architecture).dmg" })
    else {
      return nil
    }

    return version
  }

  /// 공개 API에 인증정보, 프로젝트 정보 또는 로컬 버전을 보내지 않습니다.
  static func latest() async throws -> ReleaseCheck? {
    let url = URL(
      string: "https://api.github.com/repos/Little-tale/AgentGitManager/releases/latest")!
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.setValue("AgentGitManager", forHTTPHeaderField: "User-Agent")
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    let config = URLSessionConfiguration.ephemeral
    config.urlCredentialStorage = nil
    config.httpCookieStorage = nil
    config.urlCache = nil
    let session = URLSession(configuration: config)

    defer { session.finishTasksAndInvalidate() }

    let (data, response) = try await session.data(for: request)

    switch (response as? HTTPURLResponse)?.statusCode {
    case 200:
      return try JSONDecoder().decode(ReleaseCheck.self, from: data)

    case 404:
      return nil

    default:
      throw URLError(.badServerResponse)
    }
  }
}

/// 로그인 서비스가 실행 중일 때 하루 간격으로 확인하며 설치 여부는 사용자가 결정합니다.
extension DesktopModel {
  /// 자동 조회를 끄면 예약된 작업을 종료하고 수동 확인은 유지합니다.
  func scheduleUpdates() {
    updateTask?.cancel()

    guard automaticUpdates, online else {
      return
    }

    updateTask = Task { [weak self] in
      while !Task.isCancelled {
        await self?.checkUpdates()

        do {
          try await Task.sleep(for: .seconds(86_400))
        } catch {
          return
        }
      }
    }
  }

  /// 네트워크 오류가 발생해도 이전에 발견한 업데이트 정보는 유지합니다.
  func checkUpdates() async {
    guard !checkingUpdate, !installingUpdate else {
      return
    }

    checkingUpdate = true

    defer { checkingUpdate = false }

    do {
      let latest = try await ReleaseCheck.latest()
      try Task.checkCancellation()
      newVersion = latest?.update(
        from: ReleaseCheck.current, architecture: ReleaseCheck.architecture)

      if let newVersion {
        updateStatus = "새 버전 \(newVersion)을 다운로드할 수 있습니다."
      } else {
        updateStatus = latest == nil ? "아직 게시된 정식 버전이 없습니다." : "이 Mac에 설치할 새 버전이 없습니다."
      }
    } catch {
      if !Task.isCancelled {
        updateStatus = "업데이트를 확인하지 못했습니다. 잠시 후 다시 시도하세요."
      }
    }
  }
}

/// 설치된 정식 메뉴바 서비스에서만 사용자가 선택한 업데이트를 실행합니다.
extension DesktopModel {
  var canInstallUpdate: Bool {
    let app = Bundle.main.bundleURL
    let parent = app.deletingLastPathComponent().standardizedFileURL.path
    let home = FileManager.default.homeDirectoryForCurrentUser
    let manifest = app.appendingPathComponent("Contents/Library/LaunchAgents/" + Wire.name + ".agent.plist")

    return online && bundledService && FileManager.default.fileExists(atPath: manifest.path)
      && ["/Applications", home.appendingPathComponent("Applications").path].contains(parent)
      && SMAppService.agent(plistName: Wire.name + ".agent.plist").status == .enabled
  }

  /// Git 작업 중에는 설치를 시작하지 않고 교체 중에는 새 작업을 받지 않습니다.
  func installUpdate() async {
    guard let version = newVersion, canInstallUpdate, !checkingUpdate, !installingUpdate,
      !busy, !paused, activeRequests == 0, draft == nil, migrations.isEmpty, reconnect == nil
    else {
      return
    }

    installingUpdate = true
    updateStatus = "설치 파일을 내려받고 서명과 공증을 확인하고 있습니다…"

    do {
      let app = Bundle.main.bundleURL
      let identity = try app.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
      let installer = try UpdateInstaller(app: app, version: version, team: UpdateInstaller.signingTeam())
      let folder = try await installer.prepare()
      var preserveBackup = false

      defer {
        if !preserveBackup {
          try? FileManager.default.removeItem(at: folder)
        }
      }

      let current = try app.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier

      guard canInstallUpdate, !paused, let identity, identity.isEqual(current) else {
        throw UpdateFailure.permission
      }

      updateStatus = "앱을 교체하고 다시 시작하고 있습니다…"

      do {
        try await installer.replace(in: folder) {
          let options = NSWorkspace.OpenConfiguration()
          options.createsNewApplicationInstance = true
          options.promptsUserIfNeeded = true
          options.environment = ServiceLaunch.restartEnvironment(
            parent: ProcessInfo.processInfo.processIdentifier)

          let opened = try await NSWorkspace.shared.openApplication(at: app, configuration: options)

          guard opened.processIdentifier != ProcessInfo.processInfo.processIdentifier,
            !opened.isTerminated else {
            throw UpdateFailure.restart
          }
        }
      } catch {
        if case UpdateFailure.rollback = error {
          preserveBackup = true
        }

        throw error
      }
    } catch {
      updateStatus = "설치 실패 · " + error.localizedDescription
      installingUpdate = false

      return
    }

    NSApp.terminate(nil)
  }
}
