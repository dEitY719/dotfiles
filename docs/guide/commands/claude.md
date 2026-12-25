# claude

> 자동 생성 문서입니다. 직접 편집하지 마세요 — 내용은 `shell-common/functions/ai_tools_help.sh` 의 row 함수가 SSOT 입니다.
> 재생성: `shell-common/tools/custom/gen_command_docs.sh --topic claude --force`

## 호출

- Help 진입점: `claude-help [section|--list|--all]`
- 통합 라우팅: `my-help claude [section]`
- Alias: `claude-help`

## 요약 (claude-help)

- Usage: claude-help [section|--list|--all]
- sections
    - mcp: list | get | add | remove
    - recommended: Playwright MCP | Sequential Thinking MCP
    - setup: claude-status | claude-install | claude-update | claude-uninstall | claude_init
    - sandbox: /sandbox | Auto-allow | pytest, git, npm
    - config: settings.json | autoAllow | block paths | block cmds
    - statusline: time | model | project | context | cost
    - skills: claude-skills | claude-accounts link/unlink
    - plugin: claude plugin sync + restore.sh | marketplace autoupdate
    - details: claude-help <section>  (example: claude-help mcp)

## 섹션

### mcp

- **claude mcp list** — List installed MCP servers
- **claude mcp get <name>** — Show MCP server details
- **claude mcp add <name> ...** — Add MCP server
- **claude mcp remove <name>** — Remove MCP server

### recommended

- Playwright MCP: Web browser automation
- Install: claude mcp add playwright --transport stdio -- npx -y @playwright/mcp@latest
- Sequential Thinking MCP: Logical analysis
- Install: claude mcp add sequential-thinking --transport stdio -- npx -y @modelcontextprotocol/server-sequential-thinking

### setup

- **claude-status** — Show installation status
- **claude-install / claude-update** — Install or update with the official installer — --dry-run, -y
- **claude-uninstall** — Remove CLI and preserve user data — --dry-run, -y
- **clinstall / delete_claude** — Legacy aliases
- **ensure_jq** — Install jq (required for statusline)
- **claude_init** — Initialize config & skills
- **claude_edit_settings** — Edit settings.json

### sandbox

- Use in Claude conversation: /sandbox
- Select Auto-allow mode
- pytest, git, npm auto-approved

### config

- Settings file: ~/dotfiles/claude/settings.json
- Sandbox: autoAllowBashIfSandboxed
- Auto-allow: pytest, ruff, mypy, tox
- Block: .env, ~/.aws, ~/.ssh
- Block commands: rm -rf, sudo rm

### statusline

- Real-time session information in Claude Code status bar
- 🕐 Time (morning/afternoon/night emoji + YY-MM-DD HH:MM:SS)
- 🤖 Model (emoji + display name: 🐰 Haiku, 🎼 Sonnet, 🎭 Opus)
- 📁 Project (folder name + git branch with emoji)
- 📊 Context usage percentage + weekly percentage
- 💰 Session cost (Green <$5, Orange $5-20, Red >$20)

### skills

- **claude-skills** — List available Claude Code skills
- **claude-accounts link <path|name>** — Symlink an external skill into every ~/.claude-*/skills (--dry-run, --force, --name)
- **claude-accounts link [--apply]** — Fan out all of ~/.claude/skills/* (dry-run unless --apply)
- **claude-accounts link --list** — Show external skill links per account, BROKEN ones marked
- **claude-accounts unlink <name>** — Remove that skill symlink from every account (never real dirs)
- **claude-accounts sync [--apply]** — Propagate ~/.claude skills, agents, rules and hooks into every account (dry-run unless --apply; plugin-provided names skipped unless --include-plugin-dupes; --apply prunes entries gone from ~/.claude; --only, --match, --list)
- **claude-accounts default [acct]** — Show the default + enabled accounts, or store <acct> in claude.local.sh (cron follows; --help for examples)
- **claude-accounts login <acct> [email]** — Sign that account in again and store the expected email in claude.local.sh
- **claude-accounts unsync** — Remove only the symlinks and hooks sync recorded (--only, --match)
- **skills-register <git-url>** — Register a non-github.com marketplace (all its plugins) in company/ manifest + PR; re-run updates the URL only; install via skills-sync --restore (--remove, --dry-run)
- Skills location: ~/.claude/skills/

### plugin

- **claude plugin marketplace add/remove, install/uninstall** — 자동으로 claude/plugin/*.json에 동기화됨 (hook)
- **./claude/plugin/restore.sh** — 저장소에 없는 manifest 항목만 설치 (add-only, skills-sync 4단계)
- **./claude/plugin/restore.sh --sync** — 양방향 sync — SSOT에 없는 잉여 로컬 항목까지 제거
- **./claude/plugin/restore.sh --dry-run** — 실행 없이 계획만 출력 (--sync와 조합 가능)
- **./claude/plugin/publish-sync.sh** — 로컬에 쌓인 manifest sync 커밋을 PR로 origin에 게시
- **./claude/plugin/publish-sync.sh --dry-run** — 게시할 diff만 출력, 변경 없음
- **./claude/plugin/reconcile.sh --check** — SSOT(installed_plugins) 대비 manifest drift 감지 (유령 엔트리 포함)
- **./claude/plugin/reconcile.sh --apply** — manifest를 SSOT 기준으로 재빌드 + 커밋 (drift 복구)
- **claude-plugin-list** — 설치된 플러그인을 마켓플레이스별로 요약 출력
- **claude-marketplace-autoupdate** — 모든 마켓플레이스에 autoUpdate=true 일괄 설정 (PC마다 1회)
- **claude-marketplace-autoupdate --dry-run** — 바뀔 개수만 출력, 파일은 그대로
- **claude plugin marketplace update** — auto-update와 별개로, 지금 전체 마켓플레이스를 갱신

## 엣지케이스 / 의도된 동작

아직 정리된 항목이 없습니다. 소스 주석에만 있는 동작을 발견하면
`docs/guide/commands/.notes/claude.md` 에 추가한 뒤 이 문서를 재생성하세요.

## 소스

- `shell-common/functions/ai_tools_help.sh`
- 인터페이스 규칙: `docs/.ssot/command-guidelines.md`
