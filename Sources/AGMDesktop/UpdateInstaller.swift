import Darwin
import Foundation
import Security

/// 설치된 배포판과 같은 팀의 공증된 앱만 교체 대상으로 준비합니다.
struct UpdateInstaller: Sendable {
  let app: URL
  let version: String
  let team: String

  /// 현재 프로세스의 서명에서 팀을 읽어 빌드 머신 설정에 의존하지 않습니다.
  static func signingTeam() throws -> String {
    var code: SecCode?
    var disk: SecStaticCode?
    var info: CFDictionary?

    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
      SecCodeCopyStaticCode(code, [], &disk) == errSecSuccess, let disk,
      SecCodeCopySigningInformation(disk, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        == errSecSuccess,
      let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    else {
      throw UpdateFailure.signature
    }

    return team
  }

  /// 저장소와 파일명은 앱이 구성하고 공개 릴리스에 포함된 임의 URL은 사용하지 않습니다.
  static func downloadURL(version: String, current: String) throws -> URL {
    guard version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+\z"#, options: .regularExpression) != nil,
      version.compare(current, options: .numeric) == .orderedDescending
    else {
      throw UpdateFailure.version
    }

    return ReleaseCheck.releases.appendingPathComponent("download/v\(version)")
      .appendingPathComponent("AgentGitManager-\(version)-\(ReleaseCheck.architecture).dmg")
  }

  /// 인증정보와 쿠키를 보내지 않고 임시 파일로 내려받아 같은 볼륨에 복사합니다.
  func prepare(current: String = ReleaseCheck.current) async throws -> URL {
    let url = try Self.downloadURL(version: version, current: current)
    let config = URLSessionConfiguration.ephemeral
    config.urlCredentialStorage = nil
    config.httpCookieStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForResource = 180
    let session = URLSession(configuration: config)

    defer { session.invalidateAndCancel() }

    let (file, response) = try await session.download(from: url)

    defer { try? FileManager.default.removeItem(at: file) }

    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
      http.url?.scheme == "https"
    else {
      throw UpdateFailure.download
    }

    let folder = try FileManager.default.url(
      for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)

    do {
      let image = folder.appendingPathComponent("Update.dmg")
      try FileManager.default.moveItem(at: file, to: image)
      try stage(image: image, folder: folder)

      return folder
    } catch {
      try? FileManager.default.removeItem(at: folder)

      throw error
    }
  }

  /// 서명과 공증을 확인한 디스크 이미지만 읽기 전용으로 마운트하고 복사본의 서명도 다시 확인합니다.
  func stage(image: URL, folder: URL) throws {
    guard team.range(of: #"^[A-Z0-9]{10}\z"#, options: .regularExpression) != nil else {
      throw UpdateFailure.signature
    }

    let requirement = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
      + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
      + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
    let appRequirement = requirement + " and identifier \"io.agentgitmanager.desktop\""

    try run("/usr/bin/codesign", ["--verify", "--strict", "-R=" + requirement, image.path])
    try run("/usr/sbin/spctl", ["-a", "-t", "open", "--context", "context:primary-signature", image.path])

    let mount = folder.appendingPathComponent("Volume")
    try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: false)
    try run("/usr/bin/hdiutil", [
      "attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, image.path,
    ])

    defer { try? run("/usr/bin/hdiutil", ["detach", mount.path]) }

    let source = mount.appendingPathComponent("AgentGitManager.app")
    let copy = folder.appendingPathComponent("AgentGitManager.app")

    guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
      throw UpdateFailure.signature
    }

    try FileManager.default.copyItem(at: source, to: copy)
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=" + appRequirement, copy.path])
    try run("/usr/sbin/spctl", ["-a", "-t", "execute", copy.path])

    let plist = try Data(contentsOf: copy.appendingPathComponent("Contents/Info.plist"))
    let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]

    #if arch(arm64)
      let architecture = CPU_TYPE_ARM64
    #else
      let architecture = CPU_TYPE_X86_64
    #endif

    let helpers = copy.appendingPathComponent("Contents/Helpers")
    let minimum = info?["LSMinimumSystemVersion"] as? String ?? "14.0"
    let system = ProcessInfo.processInfo.operatingSystemVersion
    let running = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"

    guard minimum.compare(running, options: .numeric) != .orderedDescending,
      Bundle(url: copy)?.executableArchitectures?.contains(NSNumber(value: architecture)) == true,
      FileManager.default.isExecutableFile(atPath: helpers.appendingPathComponent("agm").path),
      FileManager.default.isExecutableFile(atPath: helpers.appendingPathComponent("agm-mcp").path),
      info?["CFBundleShortVersionString"] as? String == version,
      info?["CFBundleIdentifier"] as? String == "io.agentgitmanager.desktop",
      info?["CFBundleExecutable"] as? String == "AgentGitManager",
      FileManager.default.fileExists(atPath: copy.appendingPathComponent(
        "Contents/Library/LaunchAgents/io.agentgitmanager.desktop.agent.plist").path)
    else {
      throw UpdateFailure.version
    }
  }

  /// 셸을 거치지 않고 시스템 도구에 인자를 개별 전달합니다.
  private func run(_ path: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice

    try process.run()
    process.waitUntilExit()

    guard process.terminationStatus == 0 else {
      throw UpdateFailure.signature
    }
  }

  /// 한 번의 파일 시스템 연산으로 앱 두 개를 맞바꾸며 실행 요청 실패 시 되돌립니다.
  @MainActor func replace(in folder: URL, launch: () async throws -> Void) async throws {
    let staged = folder.appendingPathComponent("AgentGitManager.app")

    guard renamex_np(app.path, staged.path, UInt32(RENAME_SWAP)) == 0 else {
      throw UpdateFailure.permission
    }

    do {
      try await launch()
    } catch {
      guard renamex_np(app.path, staged.path, UInt32(RENAME_SWAP)) == 0 else {
        throw UpdateFailure.rollback(folder)
      }

      throw UpdateFailure.restart
    }
  }
}

/// 자동 설치에 실패한 단계와 직접 복구하는 방법을 안내합니다.
enum UpdateFailure: LocalizedError {
  case download, signature, version, permission, restart
  case rollback(URL)

  var errorDescription: String? {
    switch self {
    case .download:
      "설치 파일을 받지 못했습니다. 잠시 후 다시 시도하세요."

    case .signature:
      "설치 파일의 서명, 공증 또는 디스크 이미지를 확인하지 못했습니다. 설치를 중단했습니다."

    case .version:
      "앱 또는 버전이 일치하지 않아 설치를 중단했습니다."

    case .permission:
      "앱을 교체할 수 없습니다. 응용 프로그램 폴더의 쓰기 권한을 확인하거나 직접 설치하세요."

    case .restart:
      "새 앱을 열지 못해 이전 버전으로 복원했습니다."

    case .rollback(let folder):
      "이전 버전으로 복원하지 못했습니다. 백업 위치는 " + folder.path + "입니다."
    }
  }
}
