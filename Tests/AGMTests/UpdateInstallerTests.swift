import XCTest

@testable import AGMDesktop

/// 설치 대상 검증과 실행 실패 시 복구를 임시 디렉터리에서 검사합니다.
@MainActor final class UpdateInstallerTests: XCTestCase {
  /// 정식 상위 버전으로만 고정된 저장소의 다운로드 주소를 구성합니다.
  func testDownloadURL() throws {
    let url = try UpdateInstaller.downloadURL(version: "0.10.0", current: "0.9.9")
    XCTAssertEqual(url.host, "github.com")
    XCTAssertEqual(url.path, "/Little-tale/AgentGitManager/releases/download/v0.10.0/AgentGitManager-0.10.0-\(ReleaseCheck.architecture).dmg")

    for invalid in ["0.9.9", "0.1.0", "../2.0.0", "1.0.0?file", "1.0.0-beta"] {
      XCTAssertThrowsError(try UpdateInstaller.downloadURL(version: invalid, current: "0.9.9"))
    }
  }

  /// 앱 실행 요청이 거절되면 이전 앱을 제자리로 복구하고 재시도할 수 있습니다.
  func testReplacement() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("staged")
    let app = root.appendingPathComponent("AgentGitManager.app")
    let copy = folder.appendingPathComponent("AgentGitManager.app")
    try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)

    defer { try? FileManager.default.removeItem(at: root) }

    let marker = app.appendingPathComponent("new")
    try Data().write(to: copy.appendingPathComponent("new"))
    let installer = UpdateInstaller(app: app, version: "0.1.2", team: "TEST")

    do {
      try await installer.replace(in: folder) {
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))

        throw UpdateFailure.restart
      }
      XCTFail("실행 실패를 감지하지 못했습니다.")
    } catch UpdateFailure.restart {
      XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    try await installer.replace(in: folder) {}
    XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
  }

  /// 실제 공개 다운로드부터 공증 검사까지 수행하며 설치된 앱은 건드리지 않습니다.
  func testPublicDownload() async throws {
    let env = ProcessInfo.processInfo.environment

    guard let version = env["AGM_TEST_RELEASE"], let team = env["AGM_TEST_TEAM"] else {
      throw XCTSkip("검증할 공개 릴리스가 필요합니다.")
    }

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)

    defer { try? FileManager.default.removeItem(at: root) }

    let installer = UpdateInstaller(app: root, version: version, team: team)
    let folder = try await installer.prepare(current: "0.0.0")

    defer { try? FileManager.default.removeItem(at: folder) }

    let cli = folder.appendingPathComponent("AgentGitManager.app/Contents/Helpers/agm")
    XCTAssertTrue(FileManager.default.isExecutableFile(atPath: cli.path))
  }

  /// 선택적으로 실제 공증 이미지를 검사하되 설치본과 로그인 서비스는 변경하지 않습니다.
  func testSignedImage() throws {
    let env = ProcessInfo.processInfo.environment

    guard let image = env["AGM_TEST_DMG"], let team = env["AGM_TEST_TEAM"] else {
      throw XCTSkip("공증된 검증 이미지가 필요합니다.")
    }

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)

    defer { try? FileManager.default.removeItem(at: folder) }

    let file = URL(fileURLWithPath: image)
    let wrong = UpdateInstaller(app: folder, version: "0.1.2", team: "0000000000")
    XCTAssertThrowsError(try wrong.stage(image: file, folder: folder))

    let mismatch = UpdateInstaller(app: folder, version: "999.0.0", team: team)
    let other = folder.appendingPathComponent("other")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)

    XCTAssertThrowsError(try mismatch.stage(image: file, folder: other)) { error in
      guard case UpdateFailure.version = error else {
        return XCTFail("버전 불일치 검사 전에 실패했습니다.")
      }
    }

    let valid = UpdateInstaller(app: folder, version: "0.1.2", team: team)
    try valid.stage(image: file, folder: folder)
  }
}
