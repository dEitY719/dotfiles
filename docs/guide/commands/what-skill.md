# what-skill

> 자동 생성 문서입니다. 직접 편집하지 마세요 — 내용은 `shell-common/functions/what_skill_help.sh` 의 row 함수가 SSOT 입니다.
> 재생성: `shell-common/tools/custom/gen_command_docs.sh --topic what_skill --force`

## 호출

- Help 진입점: `what-skill-help [section|--list|--all]`
- 통합 라우팅: `my-help what_skill [section]`
- Alias: `what-skill-help`

## 요약 (what-skill-help)

- Usage: what-skill <pattern> | list [<plugin>] | add <issue-url|issue-number> [--repo <owner/repo>] | -h
- Find a skill by name: one-line description + detail link
    - Quote a glob: what-skill 'better-*'
- sections
    - search: patterns, zsh quoting, exit codes
    - list: skills per plugin (what-skill-help ls)
    - add: import the skill table of an issue
    - data: where rows come from
- details: what-skill-help [section|--list|--all]

## 섹션

### search

- **what-skill 'better-*'** — Glob — Skills whose whole name matches the glob
- **what-skill commit** — Substring — Skills whose name contains the text
- **quoting** — zsh / bash — Quote globs. Unquoted, zsh stops with 'no matches found' (the interactive alias turns that off with noglob) and bash expands matching file names
- **what-skill '*add*'** — Reserved — add, list and help are subcommands: search those words with a glob (what-skill 'list*')
- **exit code** — 0 / 1 — 0 on a match; 1 plus the usage line when nothing matches

### list

- **what-skill --list** — Overview — One line per plugin with its number of skills; same as what-skill list
- **what-skill <plugin> --list** — Detail — Its skills with description and link; also --list <plugin> and list <plugin>. A name that two plugins share counts once, under its first source
- **<plugin>** — Glob / substring — The repo name, with or without -skills; gh lists every gh-* plugin
- **(no plugin)** — Group — Skills whose rows name no plugin repo, listed last
- **exit code** — 0 / 1 — 1 when no plugin matches or there is no skill at all

### add

- **what-skill add <issue-url>** — URL — Read the issue with gh and append its skill rows
- **what-skill add 7 --repo <owner/repo>** — Number — Defaults: WHAT_SKILL_REPO, WHAT_SKILL_HOST (else this PC's GitHub host)
- **| **<skill>** | <description> |** — Row format — Any table in the body; header, separator and other rows are ignored, \| is a literal pipe
- **already listed** — Skip — A skill already in the target file is left as it is

### data

- **what_skill.local.tsv** — Local — In XDG_DATA_HOME/dotfiles (default .local/share under home): untracked, wins over the tracked file; GHES and private-repo issues are written here
- **what_skill.tsv** — Tracked — shell-common/data: public data only; issues of a public github.com repo are written here, then commit it on a branch
- **SKILL.md** — Fallback — Skills cloned under WORKSPACE_ROOT (default: the skills workspace in para/project) without a row show the first sentence of their description; plugins without a clone are not listed

## 엣지케이스 / 의도된 동작

아직 정리된 항목이 없습니다. 소스 주석에만 있는 동작을 발견하면
`docs/guide/commands/.notes/what-skill.md` 에 추가한 뒤 이 문서를 재생성하세요.

## 소스

- `shell-common/functions/what_skill_help.sh`
- 인터페이스 규칙: `docs/.ssot/command-guidelines.md`
