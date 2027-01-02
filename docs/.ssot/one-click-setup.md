# One-click 멱등 setup 정책

## 목표

5대 PC(internal / external / public) 어디서든 두 스크립트로 공통 환경에 수렴한다(#2656).
새 도구·설정 부트스트랩은 수동 절차나 README 안내가 아니라 둘 중 하나에 편입한다.

| 스크립트 | 대상 | 스텝 |
|---|---|---|
| `./setup.sh` (필수) | 셸, git, Claude Code, 스킬 플러그인 | shell-common, Claude Code, 사전 조건, 인증과 키, bats submodule, bash, zsh, git, symlinks, claude, ssh, gh, skills-clone, plugins, verify-config |
| `./setup-extras.sh` (부록) | 다른 harness, 편의 도구 | obsidian, herdr, hermes, pyenv, agy, node, windows, vscode-extensions, vscode-settings, global-packages, apt-packages, mcporter, skills-ssot, avatar-watched-repos, verify-config |

- 새 스텝은 없어도 셸, git, Claude Code 가 동작하면 부록에 둔다.
- `setup.sh` 는 부록을 자동 호출하지 않고, 마지막에 한 줄로 안내만 한다. 부록을 쓰는
  PC 는 `git pull` 뒤 `./setup-extras.sh` 도 실행해야 최신 상태가 된다(Codex, OpenCode
  등의 스킬 링크 `skills-ssot` 포함).
- `setup-extras.sh` 는 저장된 setup mode 를 읽고 묻지 않는다. 저장된 모드가 없으면
  스텝을 하나도 실행하지 않고 `./setup.sh` 를 안내하며 실패한다.

## 규칙

- **멱등**: 재실행해도 수렴 후에는 아무것도 바꾸지 않는다. 먼저 상태를 확인한다
  (파일 존재, 링크 대상 일치 등).
- **단계 결과 3구분 (#2343 F-9)**: 단계마다 수준을 하나 고른다.
  - **critical(필수)**: 즉시 중단하고 해결 명령을 출력한다(예: `git`, `claude` 설정
    스텝 실패).
  - **optional(선택)**: 사용자가 쓰지 않는 도구면 조용히 건너뛴다(예: VS Code, OpenCode,
    Hermes 초기 설정). 서브스크립트는 `ux_info` 로 알리고, 요약 모드에도 한 줄 보일
    내용은 `shell-common/lib/setup/entry.sh` 의 `_step_digest` 에 등록한다. 실패만 요약에 모은다.
  - **notice(안내)**: 요약에 표시만 하고 계속한다(예: 게이트 단계의 빠진 항목, 스킬
    clone 실패, 플러그인 복원 잔여). 경고·실패로 집계하지 않는다.
  사용자가 의도한 부재(설정 디렉터리 없음)는 경고가 아닌 dim/info 로 출력한다.
- **재실행이 재개**: critical 실패는 그 자리에서 멈추고 명령을 출력한다. 게이트 단계의
  빠진 항목은 멈추지 않고 마지막에 명령을 모아 출력한다(#2736).
  사전 조건처럼 여러 항목을 검사하는 단계는 빠진 항목을 한 번에 모두 출력한다.
  진행 상태 파일은 두지 않는다 — 단계가 멱등이라 같은 스크립트 재실행이 곧 재개다.
- **게이트 단계 (`shell-common/lib/setup/bootstrap.sh`)**: Claude Code 설치, 사전
  조건 표(`_setup_prereq_table` SSOT), 인증과 키는 모든 모드에서
  notice 로 실행한다(#2736). sudo 가 필요 없는
  `auto` 행(`mise`, `uv`, `sops`, `age`)은 public 과 external 에서 자동 설치하고,
  internal 은 명령만 출력한다(#2657). 설치는 `env/proxy.sh` 와 `env/security.sh` 를 읽은
  환경에서 실행한다 — external 은 CA 가 적용되고, `proxy.local.sh` 는 쓰지 않으므로
  프록시는 호출한 쉘의 값을 따른다. 스킬 clone 과
  플러그인 복원은 모든 모드에서 notice 이고, public/external 은
  `restore.sh --all-accounts` 로 전체 활성 계정에 복원한다(#2681). internal 은 플러그인을
  설치하지 않고 `restore.sh --check` 만 한다(`~/.claude/settings.json` 을 gateway-cli 가 소유).
  캡처된 단계는 프롬프트와 sudo 를 쓰지 않는다 — sudo 명령은 출력만 한다.
- **apt 사전 조건은 캡처 밖에서 자동 설치 (#2652)**: `setup.sh` 는 3단계 검사 직전에
  `_setup_install_apt_prereqs` 를 `step_run` 없이 직접 호출해, 빠진 `pkg` 행(`zsh`,
  `jq`, `gh`, `socat`, 그리고 public 이 아니고 CA 파일이 있는 PC 의 `certutil`(#2709))을 `sudo apt-get` 으로 설치한다. 모든 모드에 적용하고, 빠진
  패키지가 없으면 sudo 를 부르지 않는다. TTY 나 `apt-get` 이 없거나 설치에 실패하면
  이어지는 검사 단계가 명령을 출력한다. locale(`en_US.UTF-8`)이 없으면 같은 자리에서
  `locales` 설치와 `sudo locale-gen` 까지 한다(#2665). `gh auth login`, age 키(`senv key setup`)는 대화형이라 직접 실행한다.
  `zsh` 스텝은 `zsh` 가 없어도 돌도록 `bash ./zsh/setup.sh` 로 실행한다.
- **양쪽 모드 반영**: `~/.dotfiles-setup-mode` 를 확인한다. internal PC 는 단일
  계정이며 `~/.claude/settings.json` 을 gateway-cli 가 소유한다
  (`claude/setup.sh` internal 분기는 `_claude_account_setup_one` 을 타지 않는다).
  Claude config dir 링크·복사 항목은 `_claude_link_table`
  (`shell-common/tools/custom/lib/claude_accounts_lifecycle.sh`) 한 행으로 추가하면
  internal·multi 생성과 검증에 모두 반영된다 — `modes` 칸으로 한쪽만 고른다.
  그 밖의 단계는 한쪽 경로에 추가하면 다른 쪽에도 반영한다.
- **계정별 작업**: `_claude_account_setup_one` 에 둔다(`claude-accounts` /
  `claude/setup.sh` 가 순회). 계정 루프를 새로 만들지 않는다.
- **절대경로 금지**: 추적되는 SSOT(`claude/settings.json` 등)에 `/home/<user>` 를
  쓰지 않는다. `${HOME}` / `${CLAUDE_CONFIG_DIR:-$HOME/.claude}` 를 쓰고 대상
  존재를 가드한다.
- **live 설정을 직접 고치는 도구**(예: `herdr integration install`)는 SSOT 와
  drift 를 만든다. SSOT 복사보다 먼저 실행해 복사가 이기게 하고, 스텁 바이너리로
  bats 테스트를 추가한다.

## 공용 setup lib (`shell-common/lib/setup/`, #2137)

- 새 setup 코드는 자체 symlink/backup/`log_*` 헬퍼를 만들지 않고 이 lib 를 쓴다.
  `SHELL_COMMON`(또는 `DOTFILES_ROOT`)을 export 한 뒤 필요한 파일만 source 한다
  (guard-free 라 `DOTFILES_FORCE_INIT=1` 불필요).
- `link.sh`: `dotfiles_ensure_link <src> <tgt> [--on-mismatch replace|keep] [--allow-dir] [--unmount-legacy]`
  — 같은 링크면 no-op, 실파일은 `$DOTFILES_ORIGINAL_SUFFIX` 로 백업(파일 백업은
  latest-only 로 교체, 데이터가 든 디렉터리 백업은 덮어쓰지 않음). 실파일로 두어야 하는 설정(settings.json, hermes)은
  `dotfiles_ensure_copy_once`, 디렉터리는 `dotfiles_ensure_dir`.
- **새 symlink 는 `shell-common/config/symlinks.conf` 에 행을 추가한다** — 모듈
  setup.sh 에 `ln -s` / `dotfiles_ensure_link` 로 링크 코드를 새로 쓰지 않는다.
  root `setup.sh` 의 `symlinks` 스텝(optional, `git` 뒤 · `claude` 앞)이
  `symlink-manager.sh init` 으로 적용한다(#2139). 선택 4번째 칼럼:
  `mode=public,external` / `on-mismatch=keep` / `allow-dir`. 모듈 setup.sh 에는
  권한·실행비트 같은 부가 작업만 남긴다(ssh, obsidian, herdr).
- `mode.sh`: `dotfiles_setup_mode_resolve [--mode m]` — `DOTFILES_SETUP_MODE` env >
  `--mode` > `~/.dotfiles-setup-mode`. `_dotfiles_setup_mode` 도 env 를 먼저 본다.
- `entry.sh`: root `setup.sh` 와 `setup-extras.sh` 의 공통 코드(#2656) — ux_lib 와 러너
  로드, 메인 워크트리 전환(`_setup_enter_root`), `_step_hint`, `_step_digest`.
- `runner.sh`: 아래 러너(`tools/ux_lib/step_runner.sh`)의 lib 진입점. `common.sh`:
  `_setup_lib_root`, ux_lib 로드, `log_*` shim.

## 출력 규약 (root `setup.sh`, `setup-extras.sh` 러너)

- 각 서브스크립트는 `step_run <label> <critical|optional|notice> <cmd...>` 로 실행한다.
  분류 SSOT 는 두 스크립트의 `main()` 스텝 목록 — 새 스텝도 한쪽에 등록한다.
  7단계(`_setup_phase N`, `[N/7]` 진행표)는 `setup.sh` 에만 있다.
- **드리프트 lint** (`scripts/lint_setup_steps.sh`, `mise run lint-docs`, #2142):
  `<module>/setup.sh` 는 두 스크립트 중 한쪽 `main()` 에 `./<module>/setup.sh` 로 등록하거나, 일부러
  빼는 모듈이면 `<module>/.setup-optin` 에 사유 1줄을 둔다(예: graphify — pip 수동
  설치 전제). 둘 다 없거나 둘 다 있으면, 또는 두 스크립트 양쪽에 등록하면 FAIL. 자동 발견 대신 명시 목록인 이유는
  스텝 순서가 의미를 갖기 때문이다(#2127).
- **멱등 테스트**: 새 모듈 setup.sh 는 `tests/bats/setup/<module>_setup.bats` 에서
  `run_module_setup <module> [mode]`(`tests/bats/test_helper.bash`) 로 2회 실행 +
  2회차가 `$HOME` 을 건드리지 않음을 단언한다. 외부 바이너리는 스텁 PATH 로.
- **요약 모드(기본)**: 스텝당 한 줄(`✅ <label> (N.Ns)`). 출력에 `⚠️`/`❌` 줄이
  있으면 경고 한 줄 + 해당 줄만 표시하므로, 조치가 필요한 메시지는 `ux_warning`
  한 줄에 조치까지 담는다. 서브스크립트 전체 출력은
  `${TMPDIR:-/tmp}/dotfiles-setup-<timestamp>.log`(부록은 `dotfiles-setup-extras-<timestamp>.log`)
  에 보존되고 경로는 마지막에 출력.
  터미널에서는 실행 중인 스텝의 라벨을 먼저 보여 주고 끝나면 결과 줄로 바꾼다(#2657).
- **claude 스텝 건너뜀 (#2657)**: `~/.claude/` 에 이관하지 않은 데이터가 있으면
  `claude/setup.sh` 는 설정을 적용하지 않고 끝난다. 루트 `setup.sh` 는 요약 뒤에
  "Claude 설정 미적용"과 `claude-accounts migrate`, `./setup.sh` 재실행을 출력한다.
  `herdr-install` 도 `claude/setup.sh` 를 부르며 같은 코드(`CLAUDE_SETUP_SKIP_RC`)로 건너뜀을 경고한다(#2728).
- **git 스텝의 SSH 키 (#2681)**: 새 키를 만든 실행에서만 git 줄에 키 경로를 붙이고, 복원과
  등록 방법은 "다음 할 일" 에 출력한다(#2701). setup 은 ssh-agent 를 시작하지 않는다 — 이미 실행 중인 agent 가 있을 때만
  키를 등록하고, 실패하면 경고로 표시한다.
- **다음 할 일 (#2701)**: 최종 집계 바로 뒤에 `_setup_next_steps` 가 사용자가 칠 명령을
  번호순으로 출력한다 — 셸 재시작, `gh auth login`, `senv key setup`, `senv ssh restore` 중
  해당하는 것만. 인증과 키 스텝은 무엇이 빠졌는지 한 줄만 남긴다.
- **빠진 항목 (#2736)**: Claude Code 나 사전 조건이 빠졌으면 "다음 할 일" 의 첫 번호에 항목별
  설치 명령을, 마지막 번호에 `./setup.sh` 재실행을 출력한다. 재실행은 맨 끝이어야 한다 — 새 SSH 키
  안내는 키를 만든 실행에서만 나온다. 이후 critical 스텝이 실패하면 그 조치 블록에도 출력한다.
  `jq` 가 없으면 `claude` 스텝은 이미 있는 계정 `settings.json` 을 덮어쓰지 않고 건너뛴다.
- **미완료 표시 (#2701)**: 미완료가 정상인 확인 스텝(인증과 키)은 `STEP_PENDING=1` 로
  `(exit N)` 을 숨긴다. 실제 실패를 알리는 notice 스텝에는 쓰지 않는다.
- **실패**: 빨강 블록(exit code, 로그 마지막 20줄, `bash -x` 재현 명령). critical
  은 즉시 `exit 1`, optional 은 계속 진행 후 최종 요약에 모은다. notice 는 실패해도
  info 블록 + 힌트만 출력하고 요약의 `안내 스텝:` 줄에 모은다.
- `-v` / `DOTFILES_SETUP_VERBOSE=1` (두 스크립트 공통): 캡처 없이 기존 전체 출력.
- `DOTFILES_SETUP_CHOICE=1|2|3` (`setup.sh` 만): 환경 메뉴(public/internal/external)를 묻지 않는다.
  미지정이면 러너가 묻고 `~/.dotfiles-setup-mode` 를 Enter 기본값으로 제시한다
  (비대화형이면 저장된 모드 사용, 없으면 실패). 러너는 선택값을
  `./shell-common/setup.sh --mode <mode>` 인자로 넘긴다(#2140; 단독 실행 시 우선순위
  `--mode` > `DOTFILES_SETUP_MODE` > 메뉴). 요약 모드에서 shell-common 의 tty 전용
  프롬프트(사내 계정 ID, 계정 이메일)는 건너뛰되 `ux_warning` 한 줄로 `./setup.sh -v`
  (또는 `DOTFILES_ACCOUNT_ID` / `CLAUDE_ACCOUNT_EMAIL_<account>`) 를 안내한다.

## 사례

- `_claude_install_herdr_hook` (`shell-common/tools/custom/lib/claude_accounts_lifecycle.sh`) — #1855.
