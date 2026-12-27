# Internal-PC Setup Guide (사내 PC)

`setup.sh` 옵션 `2) Internal company PC (direct connection)` 선택 시 적용되는 단일-계정 흐름. 사외 PC의 멀티-계정(`personal` + `work`) 구조와 의도적으로 다르다. 도입 배경: issue #571.

## 왜 단일 계정인가

사내 PC는 한 명의 사번 (`x-user-id: <EMPLOYEE_ID>`) 으로만 식별되므로 `~/.claude-personal` / `~/.claude-work` 같은 분리가 의미 없다. 사내 게이트웨이 설정도 `~/.claude/settings.local.json` 한 곳에만 두면 된다.

## 무엇이 다른가

| 영역 | 사내 PC (옵션 2) | 사외 PC (옵션 1, 3) |
|---|---|---|
| Config dir | `~/.claude/` 직접 사용 | `~/.claude-personal/`, `~/.claude-work/` |
| `claude-accounts` 호출 | **스킵** | `setup` + `migrate` 사용 |
| `claude-yolo` 동작 | `~/.dotfiles-setup-mode == internal` 감지 시 `~/.claude/` 강제 | `_claude_resolve_account` 로 분기 |
| `settings.local.json` 위치 | `~/.claude/settings.local.json` (저장소 밖, 직접 만드는 실파일) | 계정마다 `~/.claude-<account>/settings.local.json` (필요할 때만) |

## Claude Code 인증 (gateway-cli)

`internal` 모드 PC 의 Claude Code 인증은 2026-08-18부터 조직 LLM Gateway 전환 도구
`gateway-cli` 가 담당한다 (`gateway-cli setup && gateway-cli verify`).
(#2097 로 dotfiles 의 AWS/Bedrock 경로는 제거됐다. 기존 PC 에 남은 gitignored
`aws/aws.local.sh`, `aws/aws-config.local`, `~/.aws/config`, 그리고 예전 OTel 설치기가 만든
`/etc/claude-code/managed-settings.json` 은 dotfiles 가 더 이상 읽거나 쓰지 않는다 — 필요 없으면
직접 지운다. 새 셸은 더 이상 `CLAUDE_CODE_USE_BEDROCK` 등을 export 하지 않는다.)
`~/.claude/settings.json` 의 auth/env/model 키 소유권 상세는 `claude/AGENTS.md`
"Configuration Files" 섹션 참고 (중복 서술 생략).

1. **설치** — 아티팩트 `gateway-cli-setup.run` (~50MB 바이너리) 은 사내 전용 배포물이라
   git 에 커밋하지 않는다. 정확한 배포 URL은 사내 전용이라 이 문서(`pc-environment.md`
   의 "비밀은 적지 않는다" 원칙 적용)에는 적지 않는다 — 사내 IT 소프트웨어 배포 포털에서
   `gateway-cli` 로 검색해 받는다. `~/download/` 에 수동 다운로드해 실행하면 실체
   `~/.local/share/gateway-cli-suite/gateway-cli` + symlink `~/.local/bin/gateway-cli` 가 생긴다.
2. **`gateway-cli env --persist` 는 tracked 파일을 오염시킬 수 있다** — 이 명령이 쓰는
   `ADMIN_API_URL` / `ANTHROPIC_BASE_URL` 등은 tracked `zsh/zshrc` 가 아니라
   `~/.zshrc.local` (gitignored 개인 슬롯, #737) 에 떨어져야 한다. bash 사용자도 마찬가지
   위험이 있다 — `~/.bashrc` 는 tracked `bash/main.bash` 에 심링크되어 있다. 실제로
   tracked 쪽에 먼저 쓰였다가 수동으로 옮긴 전례가 있다.
3. **설치 확인** — `gateway-cli verify` 통과, 그리고
   `git -C "${DOTFILES_ROOT:-$HOME/dotfiles}" status` 로 `zsh/zshrc` / `bash/main.bash`
   오염 없음. 재설치하거나 두 번째 사내 PC 를 셋업할 때도 같다.

아래 "사내 게이트웨이 env 블록 추가" 는 별개 파일(`settings.local.json`) 경로다 —
Claude Code 는 계정 dir 의 이 파일을 읽지 않고, `claude-yolo` 래퍼만 `env` 블록을 export 한다
(`claude/AGENTS.md`, #2493). gateway-cli 를 대체하는 절차가 아니다.

## 사내 게이트웨이 env 블록 추가

`./setup.sh` 실행 후 다음 파일을 직접 만든다. 저장소 밖의 실파일이며, setup 은 이 파일을 만들거나 링크하지 않는다:

```bash
$EDITOR ~/.claude/settings.local.json
chmod 600 ~/.claude/settings.local.json
```

블록 형식:

```json
{
  "env": {
    "ANTHROPIC_BASE_URL": "http://llm-gateway.example.invalid:8090",
    "ANTHROPIC_AUTH_TOKEN": "",
    "ANTHROPIC_MODEL": "Qwen3.6-27B",
    "NODE_TLS_REJECT_UNAUTHORIZED": 0,
    "ANTHROPIC_CUSTOM_HEADERS": "x-user-id: <EMPLOYEE_ID>\nx-service-id: <SERVICE_ID>"
  }
}
```

`<EMPLOYEE_ID>` 자리에 본인 사번을, `llm-gateway.example.invalid` / `<SERVICE_ID>` 자리에는 사내 가이드의 실제 값을 채운다.

## env 블록은 어떻게 claude 프로세스에 도달하는가

경로는 하나다. **`claude_yolo`** (shell-common/tools/integrations/claude.sh) 가
`~/.claude/settings.local.json` 을 `jq` 로 파싱하여 셸 레벨에서 `export` 한 뒤
`command claude` 를 실행한다. Claude Code 본체는 계정 dir 의 `settings.local.json` 을
읽지 않으므로 (#2493, 프로젝트 `<repo>/.claude/settings.local.json` 만 읽는다) 래퍼 없이
실행한 `claude` 에는 이 `env` 블록이 적용되지 않는다.

이 경로는 `_claude_yolo_export_settings_env` 헬퍼가 담당하며, jq 미설치 / 파일
부재 / env 블록 부재 / JSON 파싱 실패 모두 silent no-op (회귀 0). 단위
테스트는 `tests/bats/integrations/claude_accounts.bats` 의 "settings.local.json
env block exports to shell process" 등.

## 보안 경고

1. **토큰은 저장소 밖 `~/.claude/settings.local.json` 에만 둔다** — 저장소 안 `claude/settings.local.json` 은 래퍼도 Claude Code 도 읽지 않는다. 실수로 만들어도 커밋되지 않도록 `.gitignore` 에 남겨 둔다. 확인:
   ```bash
   git check-ignore -v claude/settings.local.json
   # 출력 예: .gitignore:43:claude/settings.local.json    claude/settings.local.json
   ```
2. **`NODE_TLS_REJECT_UNAUTHORIZED=0`은 사내 자체 서명 인증서 통과용** — 외부 PC에는 절대 활성화 금지 (MITM 노출).
3. **사번 헤더는 PII** — `x-user-id` 는 `~/.claude/settings.local.json` 에 직접 적는다 (out-of-repo). 공유 SSOT `claude/settings.json` 에는 절대 넣지 않는다 (#584).

## 잘못 migrate된 사내 PC 복구

이미 `claude-accounts migrate` 를 실행해 `~/.claude-personal` / `~/.claude-work` 가 생성된 경우:

```bash
claude-accounts rollback        # 자동: 로그인된 계정 우선
# 또는
claude-accounts rollback work   # 명시
```

rollback 동작:
- 활성 계정의 `~/.claude-<active>` → `~/.claude` 로 이동
- 나머지 `~/.claude-<other>` → `~/.claude-<other>-rollback-<TS>-original` 로 백업 (자동 삭제 없음)
- 기존 `~/.claude/` 가 비어있지 않으면 `~/.claude-pre-rollback-<TS>-original` 로 백업

이후 `./setup.sh` 재실행 (옵션 2) 하면 단일-계정 심볼릭이 다시 설정된다.

## 검증

사내 PC 진단(프록시 CA·`claude`/PATH·프록시 env·settings.json `.hooks`/`.statusLine` SSOT 일치, read-only): `bash shell-common/tools/custom/diagnose_internal.sh` (#2099).

```bash
# Setup mode 확인
cat ~/.dotfiles-setup-mode    # internal

# env 블록 파일 확인 — 심볼릭이 아닌 실파일 (setup 은 만들지 않는다)
ls -la ~/.claude/settings.local.json
# → -rw------- ... /home/<user>/.claude/settings.local.json

# env 적용 확인 — 정상이면 사내 게이트웨이로 바로 연결됨.
# 만약 `Failed to connect to api.anthropic.com` 가 뜬다면:
#   1) `jq .env ~/.claude/settings.local.json` 으로 env 블록 유효성 확인
#   2) 헬퍼가 실제로 export 하는지 *subshell 내부* 에서 확인:
#        ( _claude_yolo_export_settings_env ~/.claude && env | grep '^ANTHROPIC_' )
#      6 줄이 보여야 정상. 0 줄이면 jq 미설치 또는 헬퍼 미로드 (`. shell-common/...`).
#      subshell 밖 (`env | grep ANTHROPIC_`) 은 항상 0 줄이 정상 — claude_yolo 가
#      `( ... )` 로 격리하여 사용자 셸을 오염시키지 않기 때문 (특히
#      `NODE_TLS_REJECT_UNAUTHORIZED=0` 누수 방지).
#   3) 둘 다 정상인데도 실패면 사내 게이트웨이/방화벽 이슈
claude-yolo
```

## 관련 코드

- `shell-common/setup.sh` — 환경 분기 SSOT, `~/.dotfiles-setup-mode` 작성
- `claude/setup.sh` — internal 모드일 때 single-account 분기 (`dotfiles_ensure_link --unmount-legacy`, #2138)
- `shell-common/tools/integrations/claude.sh` — `claude_yolo` F-2 분기; `shell-common/tools/custom/lib/claude_accounts_{auth,lifecycle}.sh` — `_dotfiles_setup_mode` 소비, `claude_accounts_rollback` (#2146)
- `.gitignore` — 저장소 안에 잘못 만든 `claude/settings.local.json` 의 커밋 방지

Issue/PR: #571 (분기 + 롤백 도입), #568 (멀티-계정 dispatcher 도입)
