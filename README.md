<img src="App/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="112" height="112" alt="AgentGitManager">

# AgentGitManager

**AI 코딩 도구에 GitHub 토큰이나 SSH 비밀번호를 건네지 않고, 등록한 로컬 저장소의 Git 작업을 맡기는 macOS 메뉴바 앱입니다.**

Codex나 Claude Code가 CLI 또는 MCP로 작업을 요청하면 앱이 대상 저장소와 브랜치를 확인합니다. 보호 브랜치를 변경할 때는 macOS 인증 창에 작업과 커밋을 표시하고 사용자 승인을 기다립니다.

[릴리스](https://github.com/Little-tale/AgentGitManager/releases) · [설치](#dmg로-설치) · [AI 연동](#ai-연동) · [보안 범위](SECURITY.md) · [개발 및 배포](Docs/RELEASE.md)

| 환경 | 지원 범위 |
| --- | --- |
| 운영체제 | macOS 14 이상, Apple Git 필요 |
| 인증 | GitHub 토큰·OAuth, GitHub SSH Agent, 일반 SSH 비밀번호 |
| Git 작업 | 상태·브랜치 조회, Fetch, Pull, Push, upstream 설정, Merge, Rebase, 충돌 조회·계속·취소 |
| AI 연동 | CLI와 MCP stdio, Codex·Claude Code 설정 예시 |

**[AgentGitManager 0.1.10 다운로드 · Apple Silicon](https://github.com/Little-tale/AgentGitManager/releases/download/v0.1.10/AgentGitManager-0.1.10-arm64.dmg)**

macOS 14 이상에서 사용할 수 있는 Apple 공증 완료 DMG입니다. 이번 릴리스에는 Intel용 DMG가 포함되지 않습니다. [최신 릴리스 및 SHA256 확인](https://github.com/Little-tale/AgentGitManager/releases/latest)

## DMG로 설치

1. [GitHub Releases](https://github.com/Little-tale/AgentGitManager/releases)에서 Mac에 맞는 정식 DMG를 받습니다. Apple Silicon은 `arm64`, Intel은 `x86_64`입니다. **이 Mac에 관하여**에서 칩을 확인하세요.
2. DMG를 열고 **AgentGitManager.app**을 **Applications** 폴더에 끌어다 놓습니다. 디스크 이미지를 추출한 뒤 응용 프로그램 폴더에서 앱을 실행합니다.
3. **로그인 서비스 시작**을 누릅니다. macOS에서 승인을 요구하면 시스템 설정 → 일반 → 로그인 항목에서 백그라운드 실행을 허용합니다.
4. 메뉴바의 브랜치 아이콘을 눌러 **계정 관리**를 엽니다. CLI와 MCP는 앱에 포함되어 있어 따로 설치할 필요가 없습니다.

### 로그인 서비스가 시작되지 않을 때

0.1.0에서 **로그인 서비스 다시 시작**을 누른 뒤 앱이 닫히고 같은 안내가 반복되면, 기존 앱을 종료하고 열어 둔 AgentGitManager 디스크 이미지를 모두 추출하세요. 0.1.10 정식 DMG의 앱으로 응용 프로그램 폴더의 기존 앱을 대치하고 새 디스크도 추출합니다. 설치한 앱에서 **로그인 서비스 시작**을 누르면 이전 앱의 서비스 등록을 정리합니다. 계정과 프로젝트는 삭제하지 마세요.

앱 내 업데이트 직후 메뉴바가 보이는데 CLI와 MCP가 모두 응답하지 않으면 진행 중인 Git 작업이 없는지 먼저 확인하세요. 메뉴바에서 **종료**를 선택하고 응용 프로그램 폴더의 앱을 다시 엽니다. **로그인 서비스 시작**이 보이면 누르세요. 기존 서비스 등록이 남아 있으면 앱이 연결을 확인합니다.

시스템 설정에서 백그라운드 실행을 허용했다면 앱으로 돌아오세요. 서비스 응답이 없으면 최대 12초 뒤 **로그인 서비스 복구**가 표시됩니다. 진행 중인 Git 작업이 없을 때 누르세요. 다른 앱의 로그인 항목은 초기화할 필요가 없습니다.

로컬 Git 작업에는 `/usr/bin/git`을 사용합니다. 터미널에서 `/usr/bin/git --version`을 실행했을 때 개발자 도구 설치 안내가 뜨면 명령어 라인 도구를 설치하세요. 기존 스크립트 설치를 사용 중이면 [이전 설치 제거](#이전-설치-제거)를 먼저 확인하세요.

## 계정과 프로젝트 연결

### 1. 계정 추가

**계정 관리 → 계정 추가**에서 인증 방법을 선택합니다. 계정 오른쪽 **⋯** 메뉴에서 연결 확인, 재인증, 기본 계정 변경, 삭제를 할 수 있습니다. 기본 계정은 새 프로젝트를 등록할 때만 적용됩니다.

![GitHub 토큰, OAuth 및 SSH 계정을 나란히 표시한 예시](Docs/accounts.png)

| 방식 | 준비할 내용 |
| --- | --- |
| GitHub · Personal Access Token | [토큰 생성](https://github.com/settings/personal-access-tokens/new)에서 소유자와 대상 저장소를 선택합니다. Contents 읽기 권한을 부여하고 Push가 필요하면 쓰기도 허용합니다. 앱의 보안 입력란에만 붙여넣습니다. |
| GitHub · OAuth | [OAuth App 설정](https://github.com/settings/developers)에서 Device Flow를 켠 앱의 공개 Client ID를 한 번 입력합니다. 브라우저에서 앱에 표시된 코드를 입력하고 `repo` 권한을 확인합니다. |
| 일반 SSH 서버 | 서버 주소, 포트, 사용자명을 입력합니다. 서버 관리자가 제공한 호스트 키 지문과 대조한 뒤 암호를 저장합니다. 첫 프로젝트 연결 시 읽기 권한을 검사합니다. |

GitHub SSH Agent를 쓰려면 계정 추가를 건너뛰고 프로젝트의 계정 메뉴에서 **SSH Agent**를 선택하세요. 서버 지문은 [GitHub 공식 지문](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints)과 대조하고, 사용자 키는 `ssh-add -l`에 표시된 지문으로 선택합니다. 앱에서 Agent에 접근할 수 있어야 합니다.

### 2. 프로젝트 등록

1. **프로젝트 관리 → 프로젝트 추가**에서 이미 복제한 저장소의 루트 폴더를 선택합니다. 커밋과 `.git` 디렉터리, `origin`이 필요합니다.
2. 표시 이름과 계정, 보호 브랜치를 확인합니다. GitHub 계정은 아래 세 주소 모두에서 앱 내부적으로 HTTPS를 사용합니다. 로컬 `origin`은 그대로 유지됩니다.
3. **연결 확인 및 등록**을 누릅니다. 프로젝트 목록의 **편집**에서 계정을 변경하거나 표시 이름을 바꿀 수 있습니다. 이름을 비우면 폴더명으로 돌아갑니다.

```text
https://github.com/owner/repo.git
git@github.com:owner/repo.git
ssh://git@github.com/owner/repo.git
```

### 3. Git 훅 사용하기

**프로젝트 관리 → 편집 → 이 프로젝트의 Git 훅 실행**을 켜고 저장하세요. 기본값은 꺼짐입니다. 켜면 AI 요청으로도 로컬 사용자 권한으로 스크립트가 실행되므로 신뢰하는 저장소에서만 사용하세요.

- 실행 가능한 `.git/hooks` 또는 저장소와 작업 트리의 `core.hooksPath` 경로(Husky의 `.husky/_` 등)를 사용합니다. 훅 설치와 의존성 준비는 프로젝트에서 먼저 마쳐야 합니다.
- Push 변경을 전송하기 전에 `pre-push`를 실행합니다. 실행 실패나 거부, 120초 시간 초과 시 `prePushFailed`로 중단합니다. Pull·Merge·Rebase와 추적 참조 갱신에는 로컬 Git이 해당 작업의 훅을 호출합니다.
- 셸 초기화 파일과 전역 Git 설정은 읽지 않습니다. Node 등 필요한 실행 파일이 시스템 또는 Homebrew 경로에 있는지 확인하세요.

## AI 연동

**AI 연동 설정**에서 CLI 경로나 Codex·Claude Code용 MCP 설정을 복사합니다. 앱이 설치된 위치에서 경로를 계산하므로 Mac마다 같은 사용자명을 쓸 필요가 없습니다. 클라이언트 설정 파일은 자동으로 변경하지 않습니다.

표준 DMG 설치 후 터미널에서 등록된 저장소를 확인하는 예시입니다.

```sh
AGM="/Applications/AgentGitManager.app/Contents/Helpers/agm"
"$AGM" projects
"$AGM" status --project "목록에서 복사한 UUID"
```

등록한 저장소 안에서 실행하면 `--project`를 생략할 수 있습니다. 선택자로 UUID, 고유 폴더명 또는 절대 경로를 사용합니다. 표시 이름은 앱 화면과 실행 기록에만 쓰입니다.

AI 도구에는 다음처럼 요청할 수 있습니다.

> AgentGitManager로 현재 프로젝트의 브랜치와 변경 상태를 확인해 줘. 원격 변경은 아직 하지 마.

> 현재 브랜치의 커밋을 확인하고 origin의 같은 이름 브랜치에 일반 Push해 줘.

사용 가능한 명령, MCP 도구와 실패 시 처리 방법은 [AGENT_USAGE.md](AGENT_USAGE.md)에 정리했습니다.

## 승인과 권한

**프로젝트 관리 → 편집 → 브랜치 보호**에서 **보호 브랜치 변경 시 macOS 승인 요청**을 켜거나 끈 뒤 저장하세요. 프로젝트 목록에 현재 상태가 표시됩니다.

- 새 프로젝트는 기본으로 켜져 있으며 `main`, `master`, `dev`, `release`, `release/*`를 보호합니다. 특정 브랜치만 보호하려면 목록을 쉼표로 구분해 편집하세요.
- 끄면 해당 프로젝트의 모든 브랜치에서 앱의 승인 요청을 생략합니다. 다시 켜면 저장했던 목록을 사용합니다. GitHub 등 서버의 보호 설정은 그대로 유지됩니다.
- **같은 macOS 사용자로 실행한 다른 프로세스도 요청할 수 있습니다.** 보호되지 않은 브랜치의 변경은 별도 승인 없이 실행될 수 있습니다. 필요한 저장소만 등록하고 서버의 브랜치 보호도 설정하세요.
- Fetch와 Pull은 프로젝트의 `.git`에 있는 객체를 재사용하고 원격과 차이를 확인합니다. Fetch는 `origin/*` 추적 브랜치를 갱신하며 작업 파일, 로컬 브랜치, 태그, `FETCH_HEAD`를 유지합니다. Push는 요청을 검증할 때 확인한 커밋 SHA를 직접 사용합니다.
- Pull은 기본적으로 fast-forward only입니다. 일반 강제 Push는 제공하지 않습니다. 기존 커밋을 덮어쓸 수 있는 lease 요청에는 예상 원격 SHA가 필요합니다.
- 파일 편집, 스테이징, 일반 커밋은 기존 Git 도구에서 진행합니다. 연결 작업 트리, Git LFS, 별도 pushurl 등 제약은 [SECURITY.md](SECURITY.md)를 참고하세요.

## 재부팅 후 저장소 다시 연결

0.1.10부터 볼륨 UUID와 `.git`의 inode로 저장소를 확인합니다. 업데이트 후 활성 프로젝트의 기존 식별 정보, 경로와 origin이 일치하면 자동 전환됩니다.

- **장치 번호가 변경되었습니다**라는 안내가 보이면 **프로젝트 관리 → 다시 연결**에서 경로와 origin을 확인합니다. 원래 사용하던 디스크와 저장소가 맞을 때만 **확인 후 다시 연결**을 누르세요.
- 등록을 삭제하지 않아도 됩니다. 표시 이름, 계정과 인증정보, 브랜치 보호, 훅 설정, 병합 및 리베이스 재개 기록을 유지합니다.
- UUID를 제공하지 않는 볼륨에서는 장치 번호가 바뀔 때 재확인이 필요합니다. 원래 등록한 UUID가 달라지거나 `.git` 교체 또는 origin 변경이 감지되면 다시 연결을 차단합니다.

## 오류 로그 공유

프로젝트 추가나 연결 확인에서 `unsupported`가 뜨면 **로그 복사**를 누르세요. 창을 닫았거나 AI 도구에서 오류가 났다면 **실행 기록**에서 해당 작업의 **로그 복사**를 누릅니다. 복사한 내용을 확인한 뒤 지원 요청에 붙여 넣으세요. 앱에서 자동으로 보내지 않습니다.

0.1.7부터 저장소 설정(local)과 작업 트리 설정(worktree)을 구분하고 차단된 규칙을 표시합니다. 예전 기록에 원인이 없다면 업데이트 후 프로젝트 추가나 연결 확인을 다시 시도하세요.

## 업데이트

정식 DMG로 설치한 앱은 실행 시와 이후 24시간마다 공개 GitHub Releases를 확인합니다. 새 버전이 있으면 메뉴바 아이콘이 다운로드 화살표로 바뀝니다. **설정 → 업데이트**에서 자동 확인을 끄거나 **업데이트 확인**을 누를 수 있습니다.

**0.1.3 이상**에서는 Git 작업이 끝난 뒤 **설치 후 재시작**을 누르세요. 설치 중에는 새 Git 요청을 받지 않습니다. 앱이 DMG를 다운로드하고 서명과 공증을 확인한 뒤 같은 위치에 새 버전을 설치합니다. 기존 로그인 서비스가 켜져 있으면 이전 앱 종료 후 등록을 갱신합니다. 설치한 경로와 빌드가 일치하는 서비스에서 응답이 오면 설정 창이 닫힙니다. macOS가 권한을 요청할 수 있습니다.

**0.1.2 이하에서 처음 업데이트하거나 직접 설치해야 하는 경우**에는 다음 단계를 따르세요.

1. [GitHub Releases](https://github.com/Little-tale/AgentGitManager/releases/latest)에서 Mac에 맞는 DMG를 받습니다.
2. 진행 중인 Git 작업이 끝나면 **설정 → 로그인 서비스 해제 및 종료**를 선택합니다. 계정이나 프로젝트 등록은 삭제하지 마세요.
3. 새 DMG의 앱을 기존 앱과 같은 위치에 복사하고 **대치**를 선택합니다. 이미지를 추출하고 새 앱에서 로그인 서비스를 다시 시작합니다.

같은 배포 서명 팀과 키체인 그룹을 유지하는 버전 간에는 기존 등록 정보를 사용합니다. 설치 위치를 바꾸면 AI 연동 경로도 다시 복사하세요.

## 소스에서 빌드

Swift 6을 지원하는 Xcode, CMake 3.24 이상, pkg-config, Perl, Git이 필요합니다. 저장소 루트에서 실행합니다.

```sh
bash Scripts/bootstrap.sh
swift test
open AgentGitManager.xcodeproj
```

- bootstrap은 libgit2, libssh2, OpenSSL 소스의 SHA256을 검사하고 현재 아키텍처에 맞춰 빌드합니다. 이전 버전에서 업그레이드했다면 한 번 다시 실행하세요.
- `App/Signing.xcconfig.local`에 `DEVELOPMENT_TEAM = YOUR_TEAM_ID` 한 줄을 작성합니다. 키체인 접근 그룹을 사용할 수 있는 서명과 프로비저닝이 필요합니다. 이 파일은 Git에서 제외됩니다.
- Xcode에서 **AgentGitManager → My Mac → Debug**로 실행합니다. Debug는 설치 없이 `agm-debug`와 `agm-mcp-debug`를 사용하고 앱을 종료하면 연결이 끊깁니다. Debug와 Release는 키체인을 공유하지 않습니다.
- 전체 테스트는 `uv run --no-project --with paramiko python Tests/Fixtures/ssh.py`로 실행합니다. 임시 SSH Agent, 루프백 서버, 모의 GitHub 응답을 사용합니다. 일반 `swift test`에서는 SSH 서버가 필요한 테스트를 건너뜁니다. 배포 이미지 검증 변수는 [배포 가이드](Docs/RELEASE.md)를 참고하세요.
- Release를 Xcode에서 바로 실행하면 서비스가 연결되지 않습니다. 설치 이미지는 [DMG 제작 및 공증 가이드](Docs/RELEASE.md)를 따르세요.

## 제거

완전히 제거하려면 프로젝트 등록과 저장된 계정을 먼저 삭제합니다. **설정 → 로그인 서비스 해제 및 종료**를 누르고 응용 프로그램 폴더에서 앱을 삭제합니다. 필요하면 `~/Library/Application Support/io.agentgitmanager.desktop`의 실행 기록과 AI 클라이언트의 연결 설정을 정리하세요. 로컬 계정을 삭제해도 GitHub 토큰은 폐기되지 않습니다.

### 이전 설치 제거

기존 `Scripts/install.sh`로 설치한 경우에만 다음 명령으로 사용자 서비스를 중지합니다.

```sh
launchctl bootout "gui/$(id -u)/io.agentgitmanager.desktop"
```

Finder에서 `~/Library/LaunchAgents/io.agentgitmanager.desktop.plist`, `~/Applications/AgentGitManager.app`, `~/Applications/AgentGitManagerTools`를 정리합니다. DMG로 이전할 때는 등록 정보와 키체인을 유지하고 새 앱에서 AI 연동 경로를 다시 복사하세요.
