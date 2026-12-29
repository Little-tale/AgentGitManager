/// 경로와 원격 주소 원문을 로그에 남기지 않고 등록 검증 실패 원인을 구분합니다.
public enum RepositoryChange: String, Error, Sendable {
  case deviceNumberChanged
  case volumeChanged
  case volumeUnavailable
  case repositoryReplaced
  case originChanged
  case registrationChanged

  /// 앱과 CLI가 같은 복구 안내를 표시하도록 고정된 문구만 반환합니다.
  public var explanation: String {
    let message: String

    switch self {
    case .deviceNumberChanged:
      message = "장치 번호가 달라졌습니다. 프로젝트 관리에서 ‘다시 연결’을 선택하세요."

    case .volumeChanged:
      message = "등록한 볼륨과 다릅니다. 원래 볼륨을 연결하세요."

    case .volumeUnavailable:
      message = "등록한 볼륨 UUID를 확인할 수 없습니다. 마운트 상태를 확인하세요."

    case .repositoryReplaced:
      message = "저장소 경로 또는 .git 디렉터리의 식별 정보가 달라졌습니다."

    case .originChanged:
      message = "등록한 origin과 현재 원격 주소가 다릅니다. 저장소 설정을 확인하세요."

    case .registrationChanged:
      message = "프로젝트 등록 정보가 변경되었습니다. 최신 등록 상태를 확인하세요."
    }

    return rawValue + " · " + message
  }
}
