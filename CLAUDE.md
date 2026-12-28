@AGENTS.md

# CLAUDE.md

Claude Code-only guidance. Shared project rules (Golden Rules, Context Map, graphify rules) come from the `@AGENTS.md` import above — do not restate them here.

## Commands

```bash
# Setup
./setup.sh          # Required: symlinks, environment config, Claude Code
./setup-extras.sh   # Optional: other harnesses, convenience tools (#2656)

# Lint / test tasks
mise tasks          # Full task list; definitions SSOT is mise.toml, not this file
mise run lint       # Before every commit
mise run pr-gate    # Full test suite; gh-pr:create runs it before opening the PR

# Tests (non-obvious invocations only)
./tests/test        # Runner invoked directly (mise run test wraps it in `uv run`)
./tests/test -v     # Verbose
pytest tests/integration/test_help_topics.py -v  # Single pytest file
./tests/bats/lib/bats-core/bin/bats tests/bats/functions  # Bats only

# UX demo
shell-common/tools/custom/demo_ux.sh
```

## Architecture

This repo is a modular dotfiles system. Shell config is split into three layers:

- **`bash/`** — Bash-specific entry point (`main.bash`), env, utils
- **`zsh/`** — Zsh-specific entry point (`main.zsh`), env, apps
- **`shell-common/`** — POSIX-compatible shared code, sourced by both loaders

Entry points: `setup.sh` (required install), `setup-extras.sh` (optional install), `bash/main.bash` / `zsh/main.zsh` (loaders), `mise.toml` (tasks).

### shell-common/ Directory Placement

See `shell-common/AGENTS.md` → "Decision Tree" and "Quick Reference Table" for the full placement guide.

Key rule: `tools/custom/` is **never auto-sourced** — scripts there must be called explicitly.

### Adding a New Tool Integration

See `shell-common/AGENTS.md` → "Adding a New Tool Integration (2-Step Pattern)" for the required 2-file sequence (`tools/integrations/`, `functions/*_help.sh` ending in its own `_register_help` row — no `my_help.sh` edit).

### UX Library

Output rule: `AGENTS.md` Golden Rules. Source: `shell-common/tools/ux_lib/ux_lib.sh`. Guidelines: `shell-common/tools/ux_lib/UX_GUIDELINES.md`.

### Git Hooks

`git/` manages a 2-tier hook system. Config SSOT is `git/config/hook-config.sh`. Debug with `GIT_HOOKS_DEBUG=1 git commit -m "msg"`. Hook tests are bats suites under `tests/bats/git/` (`test_hooks_*.bats`, `test_pre_push_hook.bats`, `test_prepare_commit_msg.bats`), run by `./tests/test`; standalone: `./tests/bats/lib/bats-core/bin/bats tests/bats/git`.

`git/hooks/pre-push` Layer 0 runs no tests by default (#2054). Opt in with `PRE_PUSH_TEST=1` (`mise run test-smoke`, <60s) or `PRE_PUSH_FULL_TEST=1`. The full suite gates PR creation: `gh-pr:create` runs `mise run pr-gate` (bypass `GH_PR_TEST_BYPASS=1`); CI runs `mise run test` non-blocking, not on pull requests. SSOT `docs/.ssot/local-test-policy.md`.

Protected branches: `master`, `release/*` (`main` is NOT protected so `git sync` can push it, #2033). The upstream leak guard (`git/config/pre-push-rules.sh`) is inert until `UPSTREAM_REMOTES_ERE` and `LEAK_PATTERNS_ERE` are exported; activation snippet and escape hatches: `git/AGENTS.md`. Upstream sync: `git sync` (fallback `gcp scan` only when history diverges widely).

### Claude Code Integration

`claude/statusline-command.sh` and `claude/docs/` are symlinked into each account's Claude config dir; `claude/settings.json` is copied as a real file (not symlinked) so `/model` writes don't dirty the tracked SSOT. Full symlink-vs-copy scheme and rationale: `claude/docs/config-files.md`.

**Skills no longer live in this repo (#1680)** — they live in marketplace repos (`claude/plugin/{marketplaces,plugins}.json`), developed in the `dEitY719/skills` monorepo cloned at `~/para/project/skills` (#2533; default `WORKSPACE_ROOT` is its `plugins/`, else the pre-switch `~/para/project/skills`), read as `${WORKSPACE_ROOT}/<repo>/skills/<skill>/SKILL.md`. Enumeration SSOT: `shell-common/lib/skill_sources.sh`. `scripts/setup-skills-ssot.sh` symlink-composes them into Codex / OpenCode / Gemini / agy (own `~/.gemini/config/skills` root, #1731) / Hermes. Claude Code loads them **only as plugins**; `claude/setup.sh` must not flat-compose them into `~/.claude*/skills` (duplicates every skill as an un-namespaced command). Distribution and "skill not visible" diagnosis: `docs/.ssot/skills-distribution.md`.

**Personal overrides (model, env vars)** — Claude Code reads only the project-level `<repo>/.claude/settings.local.json`; it does **not** read `settings.local.json` in the account config dir (`~/.claude/`, `~/.claude-<acct>/`) (#2493).

- **model**: pick it with `/model`. It is written to the account's **real-file** `settings.json` copy (never the repo, #940), and re-running `claude/setup.sh` preserves it while refreshing the rest from the SSOT.
- **env**: put an `env` block in the account dir's `settings.local.json`. Only the `claude-yolo` wrapper exports it; a plain `claude` run does not see it.

See `claude/docs/config-files.md` for the full preservation/migration behavior.

## Critical Rules

Shared rules (POSIX, interactive guard, sourcing, no `~/.bashrc` writes, one-click setup) live in `AGENTS.md` Golden Rules and `shell-common/AGENTS.md`.

**On lint/test failure**: fix the root cause — do not use `--no-verify` or skip hooks.

## graphify (선탐색 인덱스)

아키텍처/오리엔테이션/"X 어디 있나"/"Y가 뭘 호출하나" 류 질문은 **graphify 를 먼저** 쓴다 — 사용 규칙(`/graphify` 트리거 포함)은 `AGENTS.md` → "graphify".

`graphify-out/graph.json` 이 없을 때만 fallback 으로 `.understand-anything/knowledge-graph.json` 을 `jq` 로 구조 쿼리한다(노드 `summary`/`tags`/`edges` 만, 파일 통독 금지, 약 1.1MB). 이 그래프는 마지막 `/understand` 실행 시점 스냅샷(`.understand-anything/meta.json` 의 `gitCommitHash`)이라 드리프트 가능 — 소스가 최종 진실이다.

## Standards & References

- 운영 교훈 지식 베이스: `docs/guide/learnings/` (반복 실수 예방용 패턴 모음)
- PC 환경 SSOT (5개 PC, `~/.dotfiles-setup-mode` 모드): `docs/.ssot/pc-environment.md` — 환경에 따라 동작이 달라지는 작업(계정 전환, git host, 프록시)을 다룰 때는 우선 `cat ~/.dotfiles-setup-mode` 로 현재 모드를 확인한다.
- 스킬 배포 구조 SSOT: `docs/.ssot/skills-distribution.md` — Claude Code 는 작업 사본(`~/para/project/skills`)이 아니라 플러그인 저장소에서 스킬을 로드한다. "새 스킬이 안 보인다" 진단·`skills-sync` 단계·version bump 규칙은 여기를 본다.
- Command/help interface: `docs/.ssot/command-guidelines.md`
- GitHub Project board: `docs/.ssot/github-project-board.md`
- GitHub Discussions 운영: `docs/.ssot/discussions-policy.md`
- Naming: dash-form for user-facing aliases (`snake_case` rule: `AGENTS.md`)

<!-- my-share:changelog:begin -->
## 변경 기록 (changelog)

- 현재 OFF. changelog 를 갱신하지 않는다(허브 수집 일시 중단).
- 재활성화는 my-share 에서 `python3 scripts/changelog_toggle.py on`.
<!-- my-share:changelog:end -->

- `mise run lint-docs` 에서도 `scripts/lint_changelog_fragments.sh` 호출을 뺐다 — 게이트 비활성.
- 과거 규칙(파일명 `<YYYY-MM-DD>-<issue>.md`, `- 변경: **요약**` 포맷)과 스크립트/`tests/bats/lint/changelog_fragments.bats` 는 재개를 위해 그대로 남겨뒀다. 재개 시 my-share 토글(`changelog_toggle.py on`)과 `mise.toml` 의 `lint-docs` 를 함께 되돌린다.
- **my-share 영향**: 일일/주간 보고 허브(`my-share`)의 수집기(`scripts/report_range.py`)는 `changelog.d/` 가 비어 있어도 에러 없이 빈 결과를 반환한다 — 이 기간 동안 dotfiles 항목은 보고서에서 조용히 빠진다(수집기 오작동이 아니라 fragment 부재의 정상 결과). 재개 전까지는 dotfiles 변경 사항을 daily/weekly 보고서에서 볼 수 없다는 뜻이다.
