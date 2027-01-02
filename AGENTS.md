# Project Context

- **Objective**: Opinionated Bash dotfiles for reproducible terminal environments (WSL, Linux, macOS).
- **Stack**: Bash 5.x+, Python 3.10+, mise, Ruff, Mypy.
- **Structure**: Modular Bash (`bash/`), Zsh (`zsh/`), shared shell (`shell-common/`), Tests (`tests/`), Docs (`docs/`), Git hooks (`git/`), Claude Code (`claude/`), Windows Terminal Shift+Enter merge + Nerd Font + VS Code (`windows/setup.sh`, WSL only).

# Package Manager Configuration

All managed by `shell-common/setup.sh` (environment menu: public / internal / external).

| Manager | Config Dir | Target | Method | Gate |
|---------|-----------|--------|--------|------|
| npm | `npm/` | `~/.npmrc` | symlink | -- |
| pip | `pip/` | `~/.config/pip/pip.conf` | symlink | -- |
| uv | `shell-common/env/uv.sh` | `UV_*` env vars | computed from setup mode (no file) | -- |
| Cargo | `cargo/` | `~/.cargo/config.toml` | symlink | -- |
| NuGet | `nuget/` | `~/.nuget/NuGet/` + `~/.config/NuGet/` | symlink (dual) | -- |
| Bun | `bun/` | `~/.bunfig.toml` | symlink (internal/external) | -- |
| OpenCode | `opencode/` | `~/.config/opencode/opencode.json` | internal: rendered copy; external: symlink; public: merged file | -- |
| RPM | `rpm/` | `/etc/yum.repos.d/ds.repo` | sudo copy | RHEL 8.x + yum/dnf |
| APT | `apt/` | `/etc/apt/sources.list` | sudo copy | Ubuntu + codename match |

- **User-level** (npm/pip/cargo/nuget): symlink to `{dir}/{config}.internal`, backup+restore on switch. **System-level** (rpm/apt): sudo copy with 3-gate safety (tool exists, OS match, privilege), `MANAGED_BY_DOTFILES` marker.
- **Adding new manager**: create `{dir}/{config}.internal`, add `setup_<name>_config <mode>` in `shell-common/setup.d/`, add one word to `SETUP_REGISTRY_TOOLS` in `shell-common/setup.sh`.

# Golden Rules

## Immutable Constraints

- **100-Line Limit**: Every AGENTS.md file must be under 100 lines (enforced by `scripts/lint_agents_md_lines.sh` in `mise run lint-docs`) — use nested AGENTS.md files for detail.
- **No emojis**: Strictly prohibited everywhere (token efficiency). Single exception: the `📊 👤 🤖` glyphs inside the `ai-metrics` footer (`<details>` wrapper + `<!-- ai-metrics -->` block) of GitHub Issue/PR cards (#317 F-2, PR #320, #367).
- **Interactive Guards**: Every file that produces output starts with `case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac` (exceptions: `shell-common/AGENTS.md`).
- **Loading Order**: Respect `bash/main.bash` order: UX (`bootstrap.sh`) -> shell-common env -> help registry -> aliases -> functions -> integrations -> projects -> `bash/env/*.bash` (overrides common values). **No Direct Writes**: never write `~/.bashrc` directly; symlinks via `setup.sh` only.

## Do's & Don'ts

- **DO**: 구현 착수 전에 기록 대상을 선언한다 — "이 작업은 {이슈만 / requirement D-섹션 / ADR} 대상입니다. 근거: {여러 모듈·디렉토리에 파급되는 결정인가}. 문서부터 만들까요?" — 기존 `docs/adr/`·`docs/.ssot/`·`docs/requirement/` D-섹션과 어긋나면 구현을 멈추고 어긋난 조항과 충돌 내용을 알리며, ADR 대상 결정은 코드보다 먼저 `docs/adr/` 에 쓴다. 사소한 국소 변경은 "이슈만 대상" 한 줄로 갈음한다. 이슈에 기록 대상이 적혀 있으면 묻지 않고 따른다. 적혀 있지 않은 자동 생성 이슈(`Spawned-from:`·`Filed-by-run:` 마커)는 ADR 불필요로 판정하고 묻지 않는다. 그 밖에 답할 사용자가 없으면 판정을 이슈·PR 에 기록하고 진행하되, ADR 대상이면 멈추고 사유를 이슈에 남긴다. 기존 결정과 충돌하면 어느 경우든 멈추고 사유를 이슈에 남긴다.
- **DO**: Use `ux_lib` functions (`ux_header`, `ux_success`) for ALL user-facing output, and snake_case for all Bash functions and filenames — never raw `echo`/`printf`/`tput` for user-facing output, and never hardcode paths (use `$HOME`/relative paths).
- **DO**: Run `mise run lint` before committing; the full test suite gates PR creation (`mise run pr-gate`), not commits — see `docs/.ssot/local-test-policy.md`.
- **DO**: Use environment variables (e.g., `$SHELL_COMMON`) for sourcing files across shell contexts; test scripts in both bash and zsh.
- **DO**: Follow directory placement rules — see **[Shell Common](./shell-common/AGENTS.md)** (`aliases/` vs `functions/` vs `tools/`, Direct-Exec Guard pattern, Bash/Zsh compatibility rules, diagnostic design standards).
- **DON'T**: Commit secrets or sensitive data.
- **DON'T**: Use `${BASH_SOURCE[0]%/*}` for sourcing (bash-only, fails in zsh); use `${SHELL_COMMON}/path`.

# Standards & References

- **Coding Style**: See `shell-common/tools/ux_lib/UX_GUIDELINES.md`, `pyproject.toml`, and `mise.toml`.
- **Git Strategy**: Semantic commits (`Type: Summary`). **Shell vs Python**: logic past the shell threshold goes to `tools/py/dotfiles_tools` behind a thin shell entrypoint — see `docs/.ssot/shell-vs-python.md`.
- **One-click Setup**: `./setup.sh` (required: shell, git, Claude Code) and `./setup-extras.sh` (optional: other harnesses, convenience tools; #2656) must converge every PC idempotently (internal + external) — SSOT `docs/.ssot/one-click-setup.md`; one line per step (`step_run`, critical/optional/notice list in each `main()`, 7 phases in `setup.sh`), full log `${TMPDIR:-/tmp}/dotfiles-setup-*.log`, `-v` streams, `DOTFILES_SETUP_CHOICE=1|2|3` skips the env menu.
- **Maintenance**: Update AGENTS.md when adding new modules.

# Correction Rules

From the /correct audit (#2367, #2368) — each rule pairs with the check that fails when it regresses:

| Rule | Enforcement | Past failures |
|------|-------------|---------------|
| github.com host matching and push policy exist only as `lib/gh_host.sh` predicates (`_gh_host_is_github_com`, `_gh_push_github_com_forbidden`); guards lazy-load them, never re-implement | `gh_host.bats` T18-T25: past URL shapes pinned + T25 scan forbids a second glob copy in tracked `*.sh` | #1403, #2247, #2367 |
| Security guards fail closed when their policy reader cannot load (missing reader reads as forbidden, never allowed) | `gh_host.bats` T24 (gh_host policy reader only: absent -> forbidden) | 5x fail-open guards, fixed in #2367 (f4080406a) |
| bats suites never unset machine-local env per-file; `setup_isolated_home` in `test_helper.bash` owns it | every suite loads `test_helper.bash`; red/green proof: exported env broke 4 tests on the old helper | leak patched per-suite first, centralized in #2368 (417bf60b4) |

# Context Map

- **[Bash Module](./bash/AGENTS.md)** — Bash-specific configuration and utilities
- **[Zsh Module](./zsh/AGENTS.md)** — Zsh-specific configuration and applications
- **[Shell Common](./shell-common/AGENTS.md)** — POSIX-compatible shared utilities (env, aliases, functions, tools, projects)
- **[Git Hooks & Config](./git/AGENTS.md)** — Hook system, git config, and hook documentation
- **[Claude Code](./claude/AGENTS.md)** — Claude Code settings, multi-account routing, plugin list (skills live in marketplace repos, #1680)
- **[graphify](./graphify/AGENTS.md)** — graphify skill install + per-account links (manual opt-in)
- **[Python Tests](./tests/AGENTS.md)** — pytest suite and cross-shell compatibility checks
- **[Documentation](./docs/AGENTS.md)** — Project docs: policy SSOT, requirements, ADR, guides
- **[Hermes](./hermes/AGENTS.md)** — Hermes Agent install + config SSOT
- **[Obsidian](./obsidian/AGENTS.md)** — standalone `obsidian` command · **[agy](./agy/AGENTS.md)** — Antigravity CLI integration
- **avatar/** — public-safe issue-watcher watch list (`watched-repos.public.json`, HOME-relative `rel`); `avatar-watched-repos` renders it per PC (#2285)
- **[Global Packages](./global-packages/AGENTS.md)** — global CLI tool sync across PCs (uv tools)
- **[apt](./apt/AGENTS.md)** — apt package list compare/sync across WSL PCs (`apt/packages.sh`)
- **[mcporter](./mcporter/AGENTS.md)** — mcporter exa server key injection

<!-- my-share:changelog:begin -->
## 변경 기록 (changelog)

- 현재 OFF. changelog 를 갱신하지 않는다(허브 수집 일시 중단).
- 재활성화는 my-share 에서 `python3 scripts/changelog_toggle.py on`.
<!-- my-share:changelog:end -->

- 상세와 재개 조건은 `CLAUDE.md` → "변경 기록 (changelog)" 참고.

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

When the user types `/graphify`, use the installed graphify skill or instructions before doing anything else.

Rules:
- For codebase questions, first run `graphify query "<question>"` when graphify-out/graph.json exists. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- Dirty graphify-out/ files are expected after hooks or incremental updates; dirty graph files are not a reason to skip graphify. Only skip graphify if the task is about stale or incorrect graph output, or the user explicitly says not to use it.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
