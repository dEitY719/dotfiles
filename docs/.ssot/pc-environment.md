# PC Environment (SSOT)

내 개발 환경: **5개 PC 환경의 단일 진실 공급원(SSOT)**.

> 비밀(토큰·CA·내부 호스트·회사명)은 이 문서에 적지 않는다.
> 이 repo 가 public 이면 이 문서는 토폴로지만 담아야 한다.

## 1. 공통 전제

- 모든 PC: **Windows + WSL**. Windows 사용자명과 WSL 사용자명은 **PC마다 다름**
  → 경로를 하드코딩하지 말고 런타임에 탐지한다 (부트스트랩 스크립트 참고).
- 모드 스위치: `~/.dotfiles-setup-mode` 파일에 `internal` | `external` | `public` 중 하나 (`public` = home/개인 PC; `shell-common/setup.sh` 가 쓰는 실제 값).

## 2. PC 인벤토리 (5대)

| 모드 | 대수 | 사양 / LLM | 네트워크 | 비고 |
|------|------|-----------|----------|------|
| `internal` | 2 | 1대만 사내 local LLM 연동 가능 | 사내망 | GHES 사용 |
| `external` | 1 | 최고 사양, **Ollama 로컬 서빙** | 회사에서 외부 접속 가능 | (이 세션 PC) · Obsidian vault WSL 단일 클론 통합 (2026-09-06, Windows-native 앱 폐기) |
| `public` | 2 | 노트북, 저사양 → **local LLM 불가** | 집 | 1대: Obsidian vault WSL 단일 클론 + Linux AppImage + Local REST API 이관 (2026-10-02, Windows-native 앱은 검증 후 제거 예정) |


## 3. 접근/동기화 규칙 (모드별)

| 모드 | GitHub (common) | GHES (company) | AI 자동 태깅 |
|------|-----------------|----------------|--------------|
| `internal` | **pull only** (upstream, push 절대 금지) | **read/write** | local LLM 있는 1대만 |
| `external` | read/write | 접속 불가 | Ollama 로컬 |
| `public` | read/write | 접속 불가 | 없음 (재태깅은 다른 PC에서) |

## 4. 모드가 바꾸는 것 (코드 SSOT)

| 항목 | 위치 | 비고 |
|------|------|------|
| Claude Code 인증 | `gateway-cli setup` (조직 LLM Gateway) | `internal` → 2026-08-18~ `gateway-cli` 소유; 상세: `docs/guide/internal-pc.md` |
| Claude 계정 활성화 | `shell-common/env/claude.sh` | `internal` → work 계정만; 그 외 → personal/work/work1 |
| Claude 플러그인 저장소 | `claude/setup.sh` (`~/.claude-shared/plugins`) | 실제 저장소는 모든 모드에서 `~/.claude-shared/plugins`. `public`/`external` → 계정별 `~/.claude-<acct>/plugins` 심볼릭 링크로 공유, `internal` → `~/.claude/plugins` 단일 링크. 갱신·진단: [`skills-distribution.md`](./skills-distribution.md) (#2123) |
| 사내 식별값 | `shell-common/env/internal.local.sh` (gitignored) | `internal` PC 는 `internal.local.example` 을 복사해 실제 값 입력 (예: `DOTFILES_GHES_HOST`) — #1944. `proxy`/`security` 템플릿도 가짜 placeholder 이며 `shell-common/setup.sh` 는 기존 `*.local.sh` 를 덮어쓰지 않는다(모드 재선택 시 `*.backup.local.sh` 로 옮겼다 복원) — #1969 |
| Git host 라우팅 | `shell-common/lib/gh_host.sh` | `internal` → GHES, 그 외 → github.com |
| 프록시 자동 정리 | `shell-common/util/setup_mode.sh` | WSL2 프록시 상속 방지. 모드별 프록시 규칙(`internal`=required, `public`/`external`=forbidden)은 `_dotfiles_setup_mode_proxy` (`shell-common/util/setup_mode_read.sh`) 한 곳 — `check_proxy.sh` 도 같은 함수를 쓴다 (#1810) |
| Claude 사용량 비용 위젯 | `claude/statusline-command.sh` | `internal` 에서만 표시. `_dotfiles_setup_mode` 가 레거시 `2` 를 `internal` 로 정규화한다 (#1810) |
| 패키지 레지스트리 설정 | `shell-common/setup.sh` `_internal_src` | `internal` → npm/bun/pip/cargo/nuget symlink · rpm 복사의 소스로 gitignored `<file>.internal.local` 이 있으면 우선, 없으면 tracked `*.internal` — #1968 (아래 §5) |
| OpenCode 설정 | `setup_opencode_config` | `internal` → 렌더한 실파일, `external` → `opencode/opencode.json.external` symlink (`freellmapi` 포함), `public` → 로컬 실파일에 키 없는 `freellmapi` provider 만 병합 (symlink 아님, 기본 모델 유지) — #2746 |
| Hermes FreeLLMAPI | `hermes/freellmapi.sh` | 모드 무관: `~/.config/freellmapi/env` 에 통합 키가 있을 때만 `providers.freellmapi` 추가, 기본 provider 유지 — #2746 |
| uv registry | `shell-common/env/uv.sh` | `internal` → `UV_SYSTEM_CERTS=1` (uv 0.11 미만용 `UV_NATIVE_TLS=1` 도 함께) + `UV_EXTRA_INDEX_URL` (값은 `internal.local.sh` 의 `DOTFILES_UV_EXTRA_INDEX_URL`), 그 외 → export 없음. 파일 링크가 없어 모드와 어긋나지 않는다. 진단: `check-uv` — #2495 (아래 §6) |

## 5. internal PC: `*.internal` 실값 이관 순서 (#1968)

tracked `*.internal` 은 internal PC 에서 `~/.npmrc` 등이 직접 가리키는 **live symlink 소스**다. 이 파일들은 나중에 placeholder 로 교체될 예정이므로, 그 교체가 pull 되기 **전에** 각 internal PC 에서 한 번 (internal 모드 `./setup.sh` 가 2단계를 `--apply` 로 자동 호출하므로 1→3 만 해도 수렴한다):

1. `git pull` (이 메커니즘이 포함된 main — placeholder 교체 커밋 이전)
2. `scripts/internal-config-migrate.sh` (dry-run 으로 대상 확인) → `scripts/internal-config-migrate.sh --apply` — 각 `*.internal` 을 gitignored `*.internal.local` 로 복사(기존 파일은 절대 덮어쓰지 않음, 내용 출력 없음, `cmp` 검증, 멱등)
3. `./setup.sh` — symlink 가 `*.internal.local` 로 재지정된다

검증: `readlink ~/.npmrc ~/.config/pip/pip.conf ~/.cargo/config.toml` 가 모두 `*.internal.local` 로 끝나는지, `check-npm` 등 진단 명령이 Internal 로 표시되는지 확인. 이미 placeholder 로 바뀐 tracked 파일은 helper 가 건너뛰므로(경고) 그 경우 실값을 `*.internal.local` 에 직접 넣는다.

## 6. internal PC: uv registry URL 이관 (#2495)

`uv/uv.toml.internal` 과 `~/.config/uv/uv.toml` 링크는 없어졌다. 각 internal PC 에서 한 번:

1. 예전 실값 파일 `uv/uv.toml.internal.local` 의 `extra-index-url` 값을 `shell-common/env/internal.local.sh` 에 `export DOTFILES_UV_EXTRA_INDEX_URL="..."` 로 옮긴다 (여러 개면 공백 구분).
2. `./setup.sh` — 남은 `~/.config/uv/uv.toml` 링크를 지운다 (백업이 있으면 복원). URL 을 아직 옮기지 않았으면 살아 있는 링크는 남기고 경고한다.
3. 새 셸에서 `check-uv env` 가 `matches setup mode: internal` 을 보이는지 확인한 뒤 `uv/uv.toml.internal.local` 을 지운다.

TLS 를 가로채는 망에 있는 external PC 는 `shell-common/env/security.local.sh` 의 `CA_CERT`, `SSL_CERT_FILE` 에 설치된 CA 경로를 적고 `export UV_SYSTEM_CERTS=1` 과 `export UV_NATIVE_TLS=1` 을 켠다. uv 0.14 이상은 앞의 것만, 0.11 미만은 뒤의 것만, 그 사이 버전은 둘 다 읽는다 (#2693). CA 가 placeholder 이고 `/usr/local/share/ca-certificates/` 의 `.crt` 가 하나뿐이면 external 모드 `./setup.sh` 가 넷 다 채운다. 없거나 여러 개면 경고만 하므로 직접 적는다 (#2664). `UV_NATIVE_TLS` 만 켜진 기존 파일에는 external 모드 `./setup.sh` 가 같은 값의 `UV_SYSTEM_CERTS` 를 추가한다. 이 설정이 없으면 uv 가 `invalid peer certificate: UnknownIssuer` 로 PyPI 접속에 실패한다.

로더는 대화형 셸(`~/.bashrc`/`~/.zshrc`)에서만 돈다. 그 셸에서 띄운 프로세스(에이전트, `mise run`, git hook)는 값을 상속하지만, cron 이나 바탕 화면에서 띄운 IDE·GUI 앱(과 그 앱이 띄운 `uvx` MCP 서버)처럼 대화형 셸을 거치지 않는 실행은 받지 못한다 — internal PC 의 그런 작업은 `DOTFILES_FORCE_INIT=1` 로 `bash/main.bash` 를 source 하거나 `UV_*` 를 직접 넘긴다.
