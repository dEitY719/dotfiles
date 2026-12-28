# avatar-issue-watcher

> 자동 생성 문서입니다. 직접 편집하지 마세요 — 내용은 `shell-common/functions/avatar_issue_watcher.sh` 의 row 함수가 SSOT 입니다.
> 재생성: `shell-common/tools/custom/gen_command_docs.sh --topic avatar_issue_watcher --force`

## 호출

- Help 진입점: `avatar-issue-watcher-help [section|--list|--all]`
- 통합 라우팅: `my-help avatar_issue_watcher [section]`
- Alias: `avatar-issue-watcher`, `avatar-issue-watcher-help`

## 요약 (avatar-issue-watcher-help)

- Usage: avatar-issue-watcher-help [section|--list|--all]
- sections
    - commands: run modes (tick, --dry-run, <issue-ref>, --status, watch, label)
    - examples: manual runs, watch list, excluded labels, periodic runs (aicron/crontab)
- Full cycle, caps, gate, watch list and state paths: avatar-issue-watcher --help

## 섹션

### commands

- **avatar-issue-watcher** — Tick — Dispatch assigned open issues to /gh-flow:wave in a wt/issue-<N> worktree (cron)
- **avatar-issue-watcher --dry-run** — Preview — Print what a tick would dispatch, change nothing
- **avatar-issue-watcher <issue-ref>** — Target — Dispatch one issue (URL, owner/repo#N, #N, N) through the tick's guards
- **avatar-issue-watcher <issue-ref> --force** — Target — Same, despite an excluded label
- **avatar-issue-watcher <issue-ref> --fg** — Target — Stay in the foreground (a tty run detaches: PID + per-run log, exit=<rc> last line; skipped -> Not dispatched, exit 3)
- **avatar-issue-watcher --account <name> [<issue-ref>]** — Account — Run on ~/.claude-<name> (alias --user); unknown/disabled/logged out -> error, exit 1, no detach
- **avatar-issue-watcher --status** — Status — Rate-limit gate, saturation, gh search state
- **avatar-issue-watcher watch list** — Watch — Show the watch list file and its entries
- **avatar-issue-watcher watch add [owner/repo]** — Watch — Add/update an entry (--path P, --host H; default: cwd repo; stored as the main checkout)
- **avatar-issue-watcher watch remove [owner/repo]** — Watch — Drop an entry (default: cwd repo)
- **avatar-issue-watcher label list** — Label — Show the excluded labels and their source (env/file/default)
- **avatar-issue-watcher label add <label>...** — Label — Exclude labels (absent file: seeded from the default)
- **avatar-issue-watcher label remove <label>...** — Label — Stop excluding labels
- **avatar-issue-watcher --help** — Help — Full cycle, caps and gate rules

### examples

- **avatar-issue-watcher --dry-run** — Manual — Preview one tick without dispatching
- **avatar-issue-watcher --status** — Manual — Show gate, saturation and search state
- **avatar-issue-watcher --dry-run https://github.com/dEitY719/dotfiles/issues/2275** — Target — Preview dispatching that one issue
- **cd ~/dotfiles && avatar-issue-watcher 2275** — Target — Dispatch issue 2275 of the cwd repo (detached on a tty; prints PID + log)
- **tail -f ~/.local/state/avatar-issue-watcher/logs/<owner>-<repo>-<N>-<stamp>.log** — Target — Follow a detached run (newest 20 logs kept)
- **cd ~/dotfiles && avatar-issue-watcher 2275 --fg** — Target — Same, in the foreground
- **cd ~/dotfiles && avatar-issue-watcher --account work 2275** — Account — Dispatch issue 2275 on the work account (logged out: run claude-yolo --user work, then /login)
- **cd ~/dotfiles && avatar-issue-watcher** — Manual — cwd mode: tick only this repo
- **avatar-issue-watcher --cwd ~/dotfiles** — Manual — Watch-list tick (not cwd mode), started from any directory
- **avatar-issue-watcher watch list** — Watch — Show the watch list
- **cd ~/dotfiles && avatar-issue-watcher watch add** — Watch — Add the cwd repo
- **avatar-issue-watcher watch add dEitY719/skills --path ~/para/project/skills** — Watch — Add a repo with its checkout path
- **avatar-issue-watcher watch remove dEitY719/equinest** — Watch — Drop a repo
- **avatar-issue-watcher label list** — Label — Show the excluded labels
- **avatar-issue-watcher label add 보류** — Label — Also skip issues labelled 보류
- **avatar-issue-watcher label remove TODO** — Label — Dispatch TODO issues again
- **aicron add avatar-issue-watcher --schedule '*/1 * * * *'** — Periodic — Install the shipped aicron job
- **aicron status avatar-issue-watcher --json | jq .last_exit** — Periodic — Exit code of the last run
- **aicron run avatar-issue-watcher --dry-run** — Periodic — Run the job once by hand
- **crontab: */1 * * * * avatar-issue-watcher --cwd ~ >> ~/.local/state/avatar-issue-watcher/cron.log 2>&1** — Periodic — Plain crontab line
- Note: inside a git repo without --cwd it runs in cwd mode (that repo only, no watch list)
- Note: from cron, pass --cwd or start in $HOME so the watch list is used

## 엣지케이스 / 의도된 동작

`avatar-issue-watcher` 의 소스 주석에만 있던 동작들. 출처는
`shell-common/tools/custom/avatar_issue_watcher.sh` 의 `_iw_process_issue()`,
`_iw_issue_worktree()`, `_iw_main_checkout()` (#2281).

- 디스패치는 **탭을 열기 전에 이슈 worktree 를 확보한다.** main 체크아웃의
  `git worktree list` 에서 브랜치 `wt/issue-<N>/*` 인 worktree 를 찾아 재사용하고
  (여러 개면 index 가 가장 큰 것), 없으면 main 체크아웃에서
  `gwt spawn --wt-name issue-<N>` 을 실행한다. 경로는
  `<main 의 부모>/<project>-issue-<N>-<k>`, 브랜치는 `wt/issue-<N>/<k>`.
  herdr 탭은 그 worktree 를 cwd 로 열리고, `/gh-flow:wave <N>` 은 그 worktree 를
  재사용 모드로 채택한다.
- worktree 확보는 **이슈당 1회, 재시도 루프 밖**에서 한다. 재시도와 다음 tick 은
  같은 worktree 를 재사용하므로 `issue-<N>-2` 같은 중복이 생기지 않는다.
- worktree 를 못 얻으면 그 이슈는 **디스패치하지 않고** 에러
  (`Not dispatching <repo>#<N> — could not acquire a wt/issue-<N> worktree ...`)
  만 남긴다. main 체크아웃에서 세션을 여는 폴백은 없다.
- 실패한 attempt 정리는 **탭만 닫는다.** worktree 는 작업 보존을 위해 남기며,
  제거는 `gwt teardown` 몫이다.
- 끝난 세션(이슈 CLOSED + agent 비활성)의 탭과 worktree 는 tick 이 회수하지 않는다.
  수동으로 `avatar-tab-teardown` (기본 dry-run, `--yes` 로 탭 close, `--worktree` 로
  clean·push/머지된 worktree 제거)을 실행한다 — 상세는 `avatar-tab-teardown.md`.
- `gwt` 는 interactive guard 뒤의 셸 함수라 cron 에서는 그냥 부를 수 없다.
  watcher 는 서브셸 안에서 `DOTFILES_FORCE_INIT=1` 로 `functions/git_worktree.sh`
  와 `git_worktree_spawn.sh` 를 source 해 실행하므로 watcher 의 cwd 는 바뀌지 않는다.
  `--ai`/`--user`/`--launch` 는 쓰지 않는다 — agent 와 계정은 herdr pane 쪽이 정한다.
- repo 경로는 언제나 **main 체크아웃으로 정규화**된다
  (`git rev-parse --git-common-dir` 의 부모). worktree 안에서 cwd 모드로 실행하거나
  `watch add` 를 실행해도, watch list 에 이미 worktree 경로가 저장돼 있어도
  main 체크아웃 기준으로 동작한다.
- 계정은 `--account <name>` (`claude-yolo` 와 같은 이름의 별칭 `--user`) 로 run
  단위로 고른다 (#2348). 이 값은 그 run 에만 쓰이고 저장되지 않는다. 미지정이면
  `CLAUDE_DEFAULT_ACCOUNT` 환경변수, 그다음 `claude.local.sh` 의 `CLAUDE_DEFAULT_ACCOUNT=<name>`
  줄(직접 편집; 전용 명령 없음), 그다음 setup-mode 기본값(internal: work, 그 외: personal) 순이다
  (`shell-common/lib/claude_default_account.sh`, #2576). cron(`aicron run`)은 manifest 에
  계정 pin 이 없으면 같은 resolver 결과를 주입하므로, 계정 전환은 다음 tick 부터 cron 에도 적용된다.
  값은 `CLAUDE_ENABLED_ACCOUNTS` 화이트리스트를 그대로 통과해야 하고, 한 run 의
  모든 pane 이 같은 `CLAUDE_CONFIG_DIR=~/.claude-<name>` 을 쓴다.
- tty 에서 detach 하는 targeted run 은 **detach 전에 부모에서** 계정을 검사한다.
  미등록·디렉토리 없음·로그아웃이면 터미널(stderr)에 에러와 복구 안내
  (`claude-yolo --user <name>` 실행 후 `/login`, internal 모드는 `gateway-cli login`)를
  찍고 detach 없이 exit 1. internal 모드는 `~/.claude/settings-gateway.json` 의 `apiKeyHelper` 도
  로그인으로 인정하고, 그 파일이 있으면 pane 의 claude 에 `--settings` 로 넘긴다 (#2636).
  detach 된 자식이 곧바로 죽으면 로그의 마지막 에러 줄도 함께 출력한다.
- detach 한 부모는 자식이 herdr 탭에서 agent 를 띄우거나(로그의 `tab=<id>` 줄)
  끝날 때까지 최대 ~30초(`IW_DETACH_CHECKS`) 기다린 뒤에만 `Detached` 를 출력한다
  (#2363). best-effort 판정이다: 그 안에 둘 다 없으면(느린 worktree 준비 등)
  여전히 `Detached` 를 출력하므로, 이후 실패는 로그로 확인한다.
- targeted run 이 가드(open blocker, open PR, 실행 중 탭, cap, rate-limit gate,
  herdr 미응답)로 디스패치하지 않으면 성공이 아니다:
  `Not dispatched: <repo>#<N> — <사유>` 경고(ux_warning)와 exit 3. detach 된 run 이면
  부모가 그 사유와 로그 경로를 터미널에 출력하고 exit 3 으로 끝난다.
  하드 에러(이슈 CLOSED·읽기 실패, excluded label, 디스패치 실패)는 그대로 exit 1.
- `herdr tab create` 실패는 재시도가 남았으면 경고, 마지막 시도면 에러 줄로 남고,
  herdr 의 stderr 가 그 아래 `원인:` 줄로 붙는다.

### 다른 PC 적용 (#2285)

watch list 원본(`~/.avatars/issue-watcher/watched-repos.json`)은 PC 고유
절대경로를 담고 있어 PUBLIC dotfiles 에 그대로 올리지 않는다. 대신 repo 목록과
HOME 상대경로(`rel`)만 `avatar/watched-repos.public.json` 으로 추적하고, 각 PC
에서 렌더해 실제 파일로 병합한다.

- `./setup-extras.sh` 의 optional 스텝 `avatar-watched-repos` 가 렌더를 실행한다.
  단독 실행은 `avatar-watched-repos` (미리보기는 `--dry-run`, diff 만 출력).
- 병합 키는 `repo`. 로컬 파일에만 있는 엔트리(비공개 repo 등)는 그대로 남는다.
  양쪽에 있는 repo 는 로컬 `path` 를 유지하고 `host`/`post_merge_verify`/
  `post_merge_verify_skill` 만 추적 파일 값으로 맞춘다.
  추적 파일에만 있는 repo 는 `$HOME/<rel>` 디렉터리가 있을 때만 추가되고, 없으면 경고 후 건너뛴다.
  같은 이름이라도 로컬 엔트리의 `host` 가 다르면(사내 GHES 미러 등) PC 별
  override 로 보고 그대로 둔다.
- 새 PC 에서 아직 clone 하지 않은 repo 는 건너뛴다. clone 후 `./setup-extras.sh` 나
  `avatar-watched-repos` 를 다시 실행하면 추가된다.
- 워크스페이스 루트가 다른 PC 는 렌더 후 로컬 파일의 `path` 를 직접 고치면
  다음 렌더에서도 유지된다.
- 결과가 같으면 쓰지 않는다(백업도 없음). 바뀔 때만
  `watched-repos.json.bak-<timestamp>` 백업 후 0600 으로 쓴다.
- 어느 쪽 파일이든 JSON 이 깨져 있으면 로컬 파일을 건드리지 않고 에러로 끝난다.
- 머지 후 검증 스키마(#2296): `post_merge_verify`(JSON `true`/`false`, 키
  없으면 `false`) 가 검증 탭을 열지 정하고, `post_merge_verify_skill`
  (`gh-verify:merged` | `gh-verify:live`, 기본 `gh-verify:merged`) 이 스킬을 고른다.
- 로컬 파일에 남은 옛 키 `verify_skill: X` 는 렌더 때 `post_merge_verify: true` 와
  `post_merge_verify_skill: X` 로 이관되고 옛 키는 지워진다(재실행해도 같다).
  새 키가 이미 있으면 새 키가 이기고, 값이 위 두 스킬이 아니면 경고 후 그대로 둔다.
- 새 공개 repo 를 공유하려면 추적 파일에
  `{repo, rel[, host, post_merge_verify, post_merge_verify_skill]}` 를 추가한다.
  이후 추가하는 비공개 repo 는 로컬 파일에만 둔다.

## 소스

- `shell-common/functions/avatar_issue_watcher.sh`
- 인터페이스 규칙: `docs/.ssot/command-guidelines.md`
