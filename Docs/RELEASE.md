# macOS 배포 가이드

첫 빌드와 의존성 설치는 [README](../README.md#소스에서-빌드)를 따릅니다. DMG에는 앱, 로그인 서비스 정의, CLI, MCP, 의존성 고지를 포함합니다. 빌드와 이미지 검사만으로는 앱을 설치하거나 로그인 서비스를 등록하지 않습니다.

## 개발용 DMG

저장소 루트에서 실행합니다. Apple Development 서명과 키체인 그룹을 지원하는 프로비저닝이 필요합니다.

```sh
bash Scripts/dmg.sh
bash Scripts/check-dmg.sh dist/AgentGitManager-0.1.10-arm64-local.dmg
```

생성된 파일명에 따라 버전과 아키텍처를 바꾸세요. `-local.dmg`는 개발용 프로비저닝과 서명 정보를 포함합니다. **GitHub에 올리지 마세요.** 검사 스크립트는 이미지를 읽기 전용으로 마운트하고 앱과 두 도구의 서명, 설치 링크, 실행 권한, 로그인 서비스 정의, 개인 홈 경로 포함 여부를 확인합니다.

개발용 DMG와 배포용 DMG의 앱을 동시에 설치하지 마세요. 0.1.1부터 배포용 LaunchAgent의 Label에는 `.agent`를 붙입니다. 이전 등록 해제에 필요한 기존 plist도 함께 포함합니다. 두 정의는 같은 Mach 서비스 이름을 사용하므로 동시에 등록하지 않습니다.

## 공개용 DMG

1. Xcode 앱 타깃의 Release 버전을 `MAJOR.MINOR.PATCH`로 지정하고 빌드 번호도 올립니다. 같은 서명 팀, 번들 ID와 키체인 그룹을 유지합니다. 현재 빌드는 호스트 아키텍처 하나만 지원합니다.
2. Xcode에서 해당 아키텍처로 Archive한 후 **Developer ID Application**으로 서명된 앱을 로컬에 내보냅니다. 키체인 접근 그룹에 맞는 배포용 프로파일을 사용하고 Hardened Runtime을 유지합니다.
3. 내보낸 앱과 같은 소스에서 도구를 빌드합니다. 패키징 스크립트는 동봉하는 CLI와 MCP부터 앱, DMG 순서로 서명합니다.

```sh
DISTRIBUTION_APP="/path/to/export/AgentGitManager.app" bash Scripts/dmg.sh
```

4. [Apple 공증 안내](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)에 따라 `xcrun notarytool store-credentials AGM-notary`로 자격 증명을 키체인에 준비합니다. 아래 명령은 지정한 DMG를 Apple에 제출합니다. 승인되면 티켓을 첨부하고 Gatekeeper와 이미지 검사를 실행한 뒤 최종 파일과 SHA256을 만듭니다.

```sh
NOTARY_PROFILE=AGM-notary bash Scripts/notarize.sh dist/AgentGitManager-0.1.10-arm64-pre-notarization.dmg
```

5. 다른 Mac에서 브라우저로 다운로드해 최초 실행, 로그인 항목 승인, 재로그인, 계정 저장, 테스트 저장소 읽기와 CLI·MCP를 확인합니다. 이전 버전에서 교체 후 등록 정보가 유지되는지도 확인합니다.
6. [GitHub Releases](https://github.com/Little-tale/AgentGitManager/releases)에서 해당 커밋에 `v0.1.10`처럼 태그를 붙입니다. **최종 DMG와 SHA256만** 첨부해 정식 최신 릴리스로 게시합니다. `-local`과 `-pre-notarization` 파일은 제외합니다. 공증과 게시 작업은 자동으로 이어지지 않습니다.

| 빌드 환경 | 앱이 인식하는 예시 파일명 |
| --- | --- |
| Apple Silicon | `AgentGitManager-0.1.10-arm64.dmg` |
| Intel | `AgentGitManager-0.1.10-x86_64.dmg` |

앱은 [GitHub 최신 릴리스 API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)를 사용합니다. 태그의 숫자 버전이 설치 버전보다 높고 현재 빌드의 아키텍처와 일치하는 DMG가 있어야 알림이 나타납니다. 초안과 사전 릴리스는 제외합니다. 배포 저장소를 변경할 때는 `ReleaseCheck`의 API 주소와 브라우저 링크를 함께 수정합니다.

## 공개 전 점검

- `git status --short`와 `git diff --cached`로 개인 경로, 팀 ID, 토큰, 인증서, 프로비저닝 파일과 로컬 기록이 없는지 검토합니다. Xcode에서 팀을 다시 선택하면 프로젝트 파일에 팀 ID가 기록될 수 있습니다.
- `dist/`, `.build/`, `.deps/`, `DerivedData/`, `App/Signing.xcconfig.local`은 Git에서 제외합니다. DMG는 소스 저장소에 커밋하지 않습니다.
- 소스 이용 조건 및 정적 링크한 라이브러리의 배포 조건을 확인합니다. 패키징 시 libgit2, libssh2, OpenSSL과 일부 내장 의존성의 라이선스 파일을 `Contents/Resources/Licenses`에 복사합니다.

## 앱 내 업데이트 검증

- 배포 태그는 `vMAJOR.MINOR.PATCH`, DMG는 `AgentGitManager-MAJOR.MINOR.PATCH-ARCH.dmg` 형식을 유지합니다. 0.1.2까지는 직접 교체가 필요합니다.
- `AGM_TEST_TEAM`에 배포 팀 ID를 지정하고 `AGM_TEST_DMG`에 0.1.2 공증 DMG의 절대 경로, `AGM_TEST_RELEASE`에 공개 버전 번호를 지정해 `swift test --filter UpdateInstallerTests`를 실행합니다. 테스트는 실제 설치본과 서비스 등록을 변경하지 않습니다.
- 별도 Mac에서 이전 자동 설치 지원 버전으로 새 릴리스를 확인합니다. Git 작업 중 버튼 비활성화, 다운로드, 앱 교체, 로그인 서비스 재등록, CLI·MCP 재연결 및 계정 보존을 확인합니다.

- 0.1.4에서 앱 내 업데이트할 때 이전 서비스의 실행 플래그가 상속되는 경우를 포함합니다. 설정 앱이 이전 프로세스 종료 후 활성 서비스를 재등록하는지, 설치 경로와 빌드가 일치하는 XPC 응답 후 설정 창이 닫히는지 확인합니다. 로그인 서비스가 비활성화된 경우에는 사용자 선택을 유지합니다.
- 설치된 CLI와 새로 실행한 MCP에서 프로젝트 목록을 확인합니다. 서비스 준비 응답이 없을 때에는 5초 내에 Git 작업을 보내지 않고 중단하는지 검사합니다.
