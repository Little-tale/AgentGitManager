import AGMCore
import AGMDomain
import AGMGit
import AGMService
import AGMWire
import LocalAuthentication
import SwiftUI

/// 메뉴바와 관리 창의 상태를 관리하고 XPC 요청을 작업 처리기에 전달합니다.
@MainActor public final class DesktopModel: ObservableObject {
  @Published public var newVersion: String?
  @Published var updateStatus = ""
  @Published var checkingUpdate = false
  @Published var installingUpdate = false
  @Published private(set) var activeRequests = 0
  @Published var automaticUpdates =
    UserDefaults.standard.object(forKey: "automaticUpdates") as? Bool ?? true
  {
    didSet {
      UserDefaults.standard.set(automaticUpdates, forKey: "automaticUpdates")
      scheduleUpdates()
    }
  }
  var updateTask: Task<Void, Never>?
  @Published var accounts: [Account] = []
  @Published var projects: [Project] = []
  @Published var pending = 0
  @Published var history = Activity.load()
  @Published var paused = false
  var lastFailure: Activity?
  @Published var message = "" {
    didSet {
      if message != lastFailure?.summary {
        lastFailure = nil
      }
    }
  }
  @Published var busy = false
  @Published var draft: Project?
  @Published var reconnect: Project?
  @Published var needsConfirmation: Set<UUID> = []
  private var attemptedMigration: Set<UUID> = []
  @Published private(set) var migrations: [UUID: Task<Void, Never>] = [:]
  let vault = Vault()
  let transport = SSHTransport()
  private var listener: NSXPCListener?
  private var endpoint: Endpoint?

  #if DEBUG
    private var debugListener: DebugListener?
  #else
    private(set) var launch = ServiceLaunch(environment: ProcessInfo.processInfo.environment)

    /// 설정 창이 다시 만들어져도 같은 업데이트로 두 번 등록하지 않습니다.
    func takeUpdateParent() -> pid_t? {
      guard case .update(let parent) = launch else {
        return nil
      }

      launch = .setup

      return parent
    }
  #endif

  public var bundledService: Bool {
    let plist = Bundle.main.bundleURL.appendingPathComponent(
      "Contents/Library/LaunchAgents/" + Wire.name + ".plist")

    return FileManager.default.fileExists(atPath: plist.path)
  }

  public var online: Bool { endpoint != nil }

  private lazy var manager = Manager(
    registry: vault, transport: AuthenticatedGit(vault: vault),
    factory: { LocalRepository($0.path, hooksEnabled: $0.hooksEnabled) }
  ) { [weak self] p, r, h in
    await self?.authorize(p, r, h) ?? false
  }

  /// 개발 앱은 직접 연결을 받고 배포 앱은 LaunchAgent가 제공하는 XPC를 사용합니다.
  public init() {
    guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else {
      return
    }

    try? Activity.save(history)
    let service = Endpoint { [weak self] request in
      await self?.handle(request) ?? Response(.unavailable)
    }

    #if DEBUG

      do {
        debugListener = try DebugListener(endpoint: service)
      } catch {
        message = "개발 도구 연결을 시작하지 못했습니다. 다른 Debug 앱이 실행 중인지 확인해 주세요."

        return
      }
    #else

      guard launch == .agent else {
        return
      }

      let channel = NSXPCListener(machServiceName: Wire.name)
      listener = channel
      channel.delegate = service
      channel.resume()
    #endif
    endpoint = service
    reload()

    #if !DEBUG
      scheduleUpdates()
    #endif
  }

  /// 기존 등록이 완전히 일치할 때만 전환하며 실패한 프로젝트는 다음 검증에서 진단합니다.
  private func migrate(_ project: Project) {
    migrations[project.id] = Task { [vault] in
      defer { migrations[project.id] = nil }

      do {
        try await Task.detached(priority: .utility) {
          try vault.migrateIdentity(project)
        }.value

        reload()
      } catch RepositoryChange.deviceNumberChanged {
        needsConfirmation.insert(project.id)
      } catch Failure.keychain {
        message = "저장소 식별 정보를 저장하지 못했습니다. 키체인을 확인하고 다시 연결하세요."
      } catch {
        // 마운트 해제나 접근 거부 시 기존 키체인 값을 그대로 유지합니다.
      }
    }
  }

  /// 키체인에서 프로젝트 목록을 다시 읽고 접근 실패를 화면에 알립니다.
  func reload() {
    do {
      projects = try vault.projects()
      accounts = try vault.accounts()

      for project in projects where project.enabled && project.usesDeviceNumber {
        if attemptedMigration.insert(project.id).inserted {
          migrate(project)
        }
      }
    } catch { message = "키체인 접근을 확인해 주세요." }
  }

  /// 작업과 커밋을 표시하고 macOS 사용자 인증이 끝나면 일시 중지 여부를 다시 확인합니다.
  private func authorize(_ p: Project, _ r: Request, _ h: Snapshot) async -> Bool {
    pending += 1

    defer { pending -= 1 }
    let operation = r.lease == nil ? r.action.rawValue : "push --force-with-lease"
    let reason =
      "\(p.displayName)\n\(p.path)\n\(operation) · \(h.branch)\nHEAD \(h.sha)\n대상 \(h.target ?? "새 브랜치")"
    let allowed = try? await LAContext().evaluatePolicy(
      .deviceOwnerAuthentication, localizedReason: reason)

    return allowed == true && !paused
  }

  /// 요청을 처리하고 일시 중지로 거절한 요청까지 실행 기록에 남깁니다.
  private func handle(_ request: Request) async -> Response {
    guard !installingUpdate else {
      return Response(.busy)
    }

    activeRequests += 1

    defer { activeRequests -= 1 }

    let project = request.action == .projects ? nil : Manager.resolve(request.project, in: projects)

    if let project {
      await migrations[project.id]?.value
    }

    let name = project?.displayName ?? "—"
    let result = paused ? Response(.paused) : await manager.run(request)

    record(Activity(project: name, action: request.action.rawValue, result: result))

    return result
  }

  /// 프로젝트를 등록하기 전에 발생한 검사 실패도 실행 기록에 남깁니다.
  func recordFailure(_ error: Error, action: String) -> Activity {
    let result = (error as? RepositoryChange).map { Response(.changed, change: $0) }
      ?? (error as? UnsupportedIssue).map { Response(issue: $0) }
      ?? Response(error as? Failure ?? .gitFailed)
    let entry = Activity(project: "—", action: action, result: result)
    record(entry)

    return entry
  }

  /// 앱과 CLI의 기록에 같은 보관 기간을 적용합니다.
  private func record(_ entry: Activity) {
    history = Activity.recent([entry] + history)

    do {
      try Activity.save(history)
    } catch { message = "실행 기록을 저장하지 못했습니다." }
  }
}

/// 관리 창의 사이드바에서 선택할 수 있는 화면입니다.
public enum Panel: String, CaseIterable {
  case projects = "프로젝트 관리"
  case credentials = "계정 관리"
  case history = "실행 기록"
  case integration = "AI 연동 설정"
  case settings = "설정"
}
