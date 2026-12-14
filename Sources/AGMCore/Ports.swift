import AGMDomain
import Foundation

/// 등록된 프로젝트와 중단된 Git 작업을 관리하는 저장소입니다.
public protocol Registry: Sendable {
  /// 비활성 프로젝트를 포함한 등록 목록을 반환합니다.
  func projects() throws -> [Project]

  /// 충돌 해결을 기다리는 브랜치가 없으면 nil을 반환합니다.
  func pending(_ id: UUID) throws -> String?

  /// 작업이 중단된 브랜치를 기록하며 nil이면 기록을 지웁니다.
  func remember(_ branch: String?, for id: UUID) throws
}

/// 인증정보 없이 로컬 Git 저장소를 검사하고 조작하는 계약입니다.
public protocol Repository: Sendable {
  /// 현재 경로와 원격 주소가 등록 당시 정보와 일치하는지 확인합니다.
  func validate(_ project: Project) throws

  /// 승인 전후를 비교할 수 있도록 현재 브랜치와 작업 대상 커밋을 읽습니다.
  func snapshot(_ request: Request) throws -> Snapshot

  /// 인덱스에 해결되지 않은 충돌이 남은 파일 경로를 반환합니다.
  func conflicts() throws -> [String]

  /// 병합 또는 리베이스가 진행 중인지 확인합니다.
  func inProgress() -> Bool

  /// 검증한 스냅샷을 기준으로 로컬 작업을 실행하고 결과 목록을 반환합니다.
  func perform(_ request: Request, _ snapshot: Snapshot) throws -> [String]
}

/// 호출자가 비밀번호를 다루지 않고 원격 참조를 동기화하는 계약입니다.
public protocol Transport: Sendable {
  /// 원격 브랜치를 로컬 추적 참조에 반영합니다.
  func fetch(_ project: Project) throws

  /// 승인된 커밋을 전송하며 lease가 있으면 예상 원격 SHA와 대조합니다.
  func push(_ project: Project, head: Snapshot, lease: String?) throws
}

/// 보호 대상 작업의 프로젝트, 요청 및 커밋을 사용자에게 제시해 승인을 받습니다.
public typealias Approval = @Sendable (Project, Request, Snapshot) async -> Bool

/// 등록된 프로젝트에 대응하는 로컬 저장소를 생성합니다.
public typealias RepoFactory = @Sendable (Project) -> any Repository
