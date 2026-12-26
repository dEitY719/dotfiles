# claude/plugin/ — 플러그인·스킬 관리 코드의 위치별 역할

marketplace / plugin / skill 디렉토리를 다루는 코드는 네 곳에 나뉘어 있다. 데이터 SSOT 는
이 디렉토리의 두 파일 `marketplaces.json` · `plugins.json` 하나로 일관되고(로컬 설치 상태는
gitignored `*.local.json`), 아래 표는 **코드가 어디에 사는가** 를 고정한다 (#2147).
배포 경로·갱신 절차는 [`docs/.ssot/skills-distribution.md`](../../docs/.ssot/skills-distribution.md),
매니페스트 계약은 [`claude/docs/plugins.md`](../docs/plugins.md) 를 본다.

## 호출 그래프

```
scripts/update-skills.sh                          (skills-sync: 기본 6단계 + --restore 시 설치 단계)
 ├─ claude/plugin/git-clone-skills.sh ── marketplaces.json, skills-workspace{,-repos}.local.json, lib/gh_host.sh
 ├─ claude/plugin/git-pull-skills.sh
 ├─ claude/plugin/git-subtree-pull-skills.sh ── marketplaces.json, skills-monorepo.json, skills-ghes-only{,.local}.json, skills-upstream{,.local}.json (opt-in SKILLS_SYNC_SUBTREE_PULL=1, #2550, #2566, #2569)
 ├─ claude/setup.sh ── tools/custom/lib/claude_accounts_skills.sh (_claude_prune_workspace_skills)
 ├─ claude/plugin/update-plugins.sh ── marketplaces.json, plugins.json
 ├─ claude/plugin/restore.sh --all-accounts --check ── lib/claude_plugin_manifest.sh (읽기 전용 drift 점검, 전체 활성 계정, #2366, #2514)
 │    + 미등록 workspace marketplace 경고 ── skills-workspace-ignore.local.json (#2443)
 └─ scripts/setup-skills-ssot.sh ── lib/skill_sources.sh ── 워크스페이스 clone
scripts/update-skills.sh --restore -> claude/plugin/restore.sh --all-accounts --skip-without-claude (전체 활성 계정에 누락 설치·비활성 활성화, update 전, #2514)
                                   + git-subtree-pull-skills.sh --status (요약 끝 "미러 지연" 한 줄, 읽기 전용, #2604)
scripts/update-skills.sh upstream sync [--push] -> claude/plugin/git-subtree-pull-skills.sh --sync [--push] (미러 갱신 루프, #2604)
claude/plugin/restore.sh --sync / --all-accounts             (단독 실행: 양방향 sync, 계정별)
claude/plugin/reconcile.sh ── lib/claude_plugin_manifest.sh, plugin_sync_title.sh   (독립: drift 점검)
claude/hooks/plugin-sync-session.sh -> plugin-sync.sh ── claude_plugin_manifest.sh, plugin_sync_title.sh
claude/plugin/publish-sync.sh                     (독립: 게시)
claude/plugin/register.sh -> publish-sync.sh      (skills-register: company/ 등록·갱신·삭제 + PR, #2443)
functions/marketplace.sh, claude_plugins_core.sh, claude_plugin_list.sh   (대화형 UI, plugin/*.sh 미참조)
claude-accounts link/unlink ── tools/custom/lib/claude_accounts_skills.sh ── lib/skill_sources.sh
```

## 소비자와 생산자: `--restore` 와 `upstream sync`

| 명령 | 역할 | 바꾸는 것 |
|------|------|-----------|
| `skills-sync --restore` | 소비자 — 이 PC 의 전체 활성 계정 설치를 marketplace 에서 채우고 갱신 | 플러그인 저장소와 각 계정의 `enabledPlugins`. 미러는 바꾸지 않고, 밀렸으면 요약 끝에 한 줄로 알린다 |
| `skills-sync upstream sync` | 생산자 — upstream 이 앞선 plugin 을 모노레포에 병합 (marketplace drift 해소 포함) | 모노레포 clone 의 로컬 커밋 |
| `skills-sync upstream sync --push` | 위 + push, CI run 대기, 미러 버전 확인 | 모노레포 origin (미러 release 는 CI 가 한다) |

로컬 전용 변경이 있는 plugin 은 `upstream sync` 가 건너뛰고 표시한다. 확인한 뒤
`skills-sync upstream pull <repo> [--adopt]` 로 병합하고 sync 를 다시 실행한다.

subtree 밖 루트 파일(`scripts/`, `tests/`, `CLAUDE.md` 등)은 upstream 과 내용이 다를 때 경고만 한다(#2619).
`skills-sync upstream port-root` 가 파일별 diff 확인 후 로컬 커밋으로 포트하고, 포트하지 않을 변경은
`skills-sync upstream root-synced` 로 확인했다고 기록한다(#2621).

## 역할표

| 위치 | 역할 | 포함 |
|------|------|------|
| `claude/plugin/*.sh` | 실행 단위 — 한 가지 일을 끝까지 | clone · pull · update · reconcile · restore · publish |
| `shell-common/lib/claude_plugin_manifest.sh`, `skill_sources.sh` | 데이터 접근 — SSOT 파일·워크스페이스를 읽기만 | 매니페스트 union, 스킬 소스 열거, 워크스페이스 소속 판정 |
| `scripts/update-skills.sh`, `scripts/setup-skills-ssot.sh` | 사용자 / setup 진입점 | skills-sync 오케스트레이션, 비-Claude 하네스 합성 |
| `shell-common/functions/marketplace.sh`, `claude_plugins_*.sh`, `claude_plugin_list.sh` | 대화형 UI | 목록·검색·설치 메뉴, help |
| `claude/hooks/plugin-sync*.sh` | 세션 훅 | PostToolUse / SessionStart·Stop SSOT-diff 동기화 |
| `shell-common/tools/custom/lib/claude_accounts_skills.sh` | Claude Code 계정 skills/ 디렉토리 | 실디렉토리 정규화, 예전 flat 링크 정리, `claude-accounts link/unlink` |

훅 경로(`plugin-sync.sh`)는 `claude/settings.json` 에 하드코딩돼 있어 옮기지 않는다 (#584).

## 스킬 디렉토리: 하네스별 정책은 다르고 판정 규칙은 하나

- **판정 규칙(SSOT)** — "이 링크가 워크스페이스를 가리키나" 는 `skill_sources.sh` 의
  `_skill_under_workspace` 한 곳뿐이다. `setup-skills-ssot.sh` 의 `skill_source_is_managed`
  와 계정 lib(prune / `link --list` / `link` fan-out 제외)가 모두 이것을 호출한다.
- **정책은 의도적으로 다르다** — Codex / OpenCode / agy 는 워크스페이스 스킬을 **합성**하고
  관리 대상 dir-symlink 만 마이그레이션한다(`link_skills_compose`). Claude Code 계정은
  플러그인으로만 로드하므로 워크스페이스 링크를 **정리만** 하고(`_claude_prune_workspace_skills`,
  #2018 dangling 정리 포함) dir-symlink 는 무엇을 가리키든 실디렉토리로 바꾼다
  (`_claude_prepare_skills_dir`). 정리 개수는 `CLAUDE_WS_SKILLS_PRUNED` 로 같은 셸의
  `claude/setup.sh` 요약에 누적되므로, 이 두 함수는 별도 프로세스가 아니라 source 되는 lib 에 있다.

## 새 기능은 어디에

1. 플러그인 설치·갱신·게시처럼 한 번 실행하고 끝나는 작업 → `claude/plugin/<verb>.sh`
2. `plugins.json` / 워크스페이스를 읽는 판정·열거 → `shell-common/functions/` 의 데이터 접근 파일
3. 여러 단계를 묶어 사용자가 한 번에 부르는 것 → `scripts/update-skills.sh` 의 단계 추가
4. 사람이 메뉴로 고르는 것 → `functions/marketplace.sh` 계열 UI
5. 세션 시작·도구 실행에 자동으로 붙는 것 → `claude/hooks/plugin-sync*.sh` (settings.json 경로 불변)

`restore.sh` 는 매니페스트에 남아 있는 설치된 플러그인을 대상 계정에서 다시 활성화한다. 의도적으로 비활성화했더라도 복원 시 활성화되며, `--check` 는 설치됐지만 비활성인 항목을 WARN 으로 보고한다.
