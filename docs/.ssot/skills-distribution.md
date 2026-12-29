# 스킬 배포 구조 (작업 사본 vs Claude 플러그인 저장소)

스킬은 모노레포 `dEitY719/skills` 에서 개발하고, 그 `plugins/<repo>/` 가 split 미러
`dEitY719/<repo>` (읽기 전용)로 배포된다 (#2532). 미러에서 다시 두 경로로 배포된다. **Claude Code 는 작업 사본을 읽지 않는다** — 작업 사본만
갱신하고 Claude 에 새 스킬이 안 보이는 실수가 반복돼 이 문서를 둔다 (#2123).

## 1. 배포 경로

```
모노레포 dEitY719/skills ──scripts/release.sh──> split 미러 dEitY719/<repo> ──> marketplace
모노레포 ──git clone/pull──> ~/para/project/skills  (작업 사본, 스킬 루트 plugins/<repo>)
GitHub repo ──git pull──> ${WORKSPACE_ROOT:-~/para/project/skills}/<repo>   (전환 전 작업 사본)
                            └─ 심볼릭 링크 / external_dirs ─> Codex / agy / OpenCode / Hermes  (즉시 반영)
GitHub repo ──claude plugin marketplace update + claude plugin update──>
            플러그인 저장소: marketplaces/<mkt>  +  cache/<mkt>/<plugin>/<version>
                            └─> Claude Code  (여기서만 로드, 세션 시작 시)
```

- 작업 사본: `claude/plugin/git-clone-skills.sh` / `git-pull-skills.sh` 가 모노레포
  (`claude/plugin/skills-monorepo.json`, PC별 `skills-monorepo.local.json` 오버라이드)를
  `~/para/project/skills` 에 clone/pull 하고, `plugins/` 에 있는 미러는 개별로 받지 않는다.
  그 경로가 아직 개별 clone 폴더면 `~/para/project/skills-monorepo` 에 받고 전환 명령을 WARN
  으로 안내한다(`mv skills skills.pre-monorepo` -> `mv skills-monorepo skills`, 자동 이름 변경 없음).
  `WORKSPACE_ROOT` 기본값은 `~/para/project/skills/plugins` 가 있으면 그것, 없으면
  `~/para/project/skills` (#2533).
- 작업 사본 열거 SSOT: `shell-common/lib/skill_sources.sh`. 비-Claude 도구 합성:
  `scripts/setup-skills-ssot.sh`.
- 이 코드들이 사는 위치별 역할표와 "새 기능은 어디에" 결정 트리:
  [`claude/plugin/README.md`](../../claude/plugin/README.md) (#2147).
- Claude Code 쪽 목록 SSOT: `claude/plugin/{marketplaces,plugins}.json`. 신규 등록·설치는
  `claude/plugin/restore.sh`, 이미 설치된 것의 갱신은 `claude/plugin/update-plugins.sh`.
  둘 다 `skills-sync` 단계다 (#2344) — restore 는 owner 필터 없이 매니페스트 전체 중
  저장소에 **없는 것만**, update 는 `dEitY719` 마켓플레이스 중 **있는 것만** 다룬다.
- dEitY719 마켓플레이스에는 `autoUpdate` 가 없다. 명시적으로 갱신하지 않으면 설치 시점
  버전에 머문다 (사례: gh-flow 가 0.1.13 에 머문 채 소스는 0.2.0).

## 2. 모드별 플러그인 저장소 위치

| 모드 | 실제 저장소 | 계정 경로 | 비고 |
|------|-------------|-----------|------|
| public / external | `~/.claude-shared/plugins` | `~/.claude-<acct>/plugins` → 심볼릭 링크 | 한 번 갱신하면 모든 계정에 반영 |
| internal | `~/.claude-shared/plugins` | `~/.claude/plugins` → 심볼릭 링크 (단일 계정) | `claude/setup.sh` internal 분기가 수렴시킨다. setup 재실행 전 PC 는 `~/.claude/plugins` 가 실제 폴더일 수 있다 — `ls -la ~/.claude/plugins` 로 확인 |

`update-plugins.sh` 는 internal 이면 `CLAUDE_CONFIG_DIR=~/.claude`, 그 외는
`~/.claude-<account>` (기본 personal, `--user`) 로 `claude plugin` 을 실행한다. 저장소가
공유이므로 계정 하나로 돌리면 충분하다. 모드 판별: `cat ~/.dotfiles-setup-mode`
([pc-environment.md](./pc-environment.md) §4).

## 3. `skills-sync` 기본 6단계 (`scripts/update-skills.sh`)

| 단계 | 스크립트 | 갱신 대상 |
|------|----------|-----------|
| 1/6 | `claude/plugin/git-clone-skills.sh` | 없는 작업 사본 clone (모노레포: `claude/plugin/skills-monorepo.json` + gitignored `skills-monorepo.local.json`, 그 `plugins/` 에 있는 repo 는 개별 clone 생략, #2533. 선택: gitignored `claude/plugin/skills-workspace.local.json` 의 `{"<repo>": "<folder>"}` 로 폴더명 변경, #2241. 폴더를 하드코딩한 `scripts/measure-skill-descriptions.sh` (`authoring-skills`) 는 매핑을 따르지 않는다. 추가 clone 대상: gitignored `claude/plugin/skills-workspace-repos.local.json` 의 `{"<name>": "<owner>/<repo>"}` 를 tracked manifest 와 합집합으로 읽고 owner 필터를 거치지 않는다, #2244. overlay 값의 `<repo>` 가 manifest 값과 같으면 overlay 가 그 manifest 항목을 대체한다(fork/미러 clone), 형식이 틀린 overlay 값은 대체에 참여하지 않는다. 이름 비교는 대소문자를 무시한다(GitHub slug 와 같음): 로컬 폴더명·folder map 키·모노레포 검사는 manifest 철자를 따르고 clone URL 은 overlay 철자를 유지하며, 두 철자 중 어느 쪽 폴더에 있는 기존 clone 이든 재사용한다, #2548. 이미 clone 된 작업 사본의 origin 은 바꾸지 않는다(overlay 와 다르면 경고). 모노레포가 제공하는 repo 는 overlay 로도 clone 하지 않는다(INFO 만, 모노레포 설정이 그 repo 를 더 이상 제공하지 않으면 overlay 항목이 standalone clone fallback 이 된다, #2546), #2544 — 훅이 쓰고 restore.sh 가 marketplace 로 등록하는 `marketplaces.local.json` 은 읽지 않는다) |
| 2/6 | `claude/plugin/git-pull-skills.sh` | 작업 사본 갱신 — fetch(재시도·timeout, #2512) 후 ff-only, 안 되면 rebase (upstream fetch 실패 시 origin 만 merge, 경고) |
| 2b (opt-in) | `claude/plugin/git-subtree-pull-skills.sh` | `SKILLS_SYNC_SUBTREE_PULL=1` (또는 `--only subtree-pull`) 일 때만, #2550 — 모노레포 `plugins/<repo>` 중 tracked `marketplaces.json` 에 `<owner>/<repo>`(또는 git URL)로 등록된 것의 upstream(`https://<host>/<owner>/<repo>.git`, `<owner>/<repo>` 단축형은 setup-mode 와 무관하게 항상 github.com, #2554) 변경을 bash 로 감싼 `git subtree merge` 로 로컬 반영. 변경 없음(트리 동일·이미 병합·모노레포 `subtree split` 에 포함)이면 커밋 없음. 충돌은 그 repo 만 `merge --abort` + WARN, 요약에 "수동 pull 필요" 목록. push 하지 않는다("push 대기 N건") · #2561: 대상이 아닌(`marketplaces.json` 에 없는) `plugins/<repo>` 는 요약에 "제외: <repo> (marketplaces.json 에 없음)". `--plugin <repo>[,..]` 은 그 repo 만 대상으로 하며 manifest 에 없어도 upstream `<모노레포 owner>/<repo>` 로 지정(없는 repo 는 exit 2; 이 옵션들은 subtree-pull 스텝을 켠다). #2566: `<모노레포 owner>` 는 tracked `skills-monorepo.json` 값만 쓴다(`.local.json` 오버라이드는 clone 위치만 바꾼다). `claude/plugin/skills-ghes-only.json` + gitignored `skills-ghes-only.local.json`(폴더명 JSON 배열)에 있고 manifest 에 없는 repo 는 fetch 없이 "upstream 없음 (GHES 전용)" 으로 표시하며 fetch 실패·제외로 세지 않는다. #2569: `claude/plugin/skills-upstream.json` + gitignored `skills-upstream.local.json`(`{"<repo>": "<owner>/<repo>" 또는 git URL}`, overlay 가 키 단위로 우선)은 규칙으로 닿지 않는 fork(예: `superpowers-skills` -> `obra/superpowers`)의 upstream 을 재지정한다 — `marketplaces.json` 매칭과 `<모노레포 owner>/<repo>` 규칙보다 우선하고, 형식이 틀린 항목은 경고 후 건너뛰고(유효한 tracked 값이 있으면 그것을, 없으면 그 폴더를 건너뜀 — 기본 upstream 으로 되돌아가지 않음), 읽을 수 없는 파일은 실행을 중단하며(fail closed), `plugins/<repo>` 폴더가 없는 키는 건너뛴다(tracked 키는 모든 PC 에 적용되므로 조용히 — 단 대소문자만 다른 폴더가 있으면 경고, overlay 키는 오타일 수 있어 경고, #2571), 요약에 "<repo>: <값> 와 비교 (upstream 재지정)" 를 표시한다. 재지정된 repo 는 모노레포 전용 변경을 가진 fork 일 수 있어 `--on-conflict upstream\|ours` 가 변경 파일 목록을 보여주고 `--yes` 또는 대화형 확인을 요구한다(비대화형 + `--yes` 없음 = 거부, abort/status 는 확인 없음). `--status` 는 fetch 실패가 있으면 exit 1(병합 실행은 exit 0 유지). `--on-conflict abort\|upstream\|ours` — 충돌한 repo 에만 적용(깨끗한 병합은 모노레포 수정 유지). 기본 abort, upstream 은 바뀔 파일 목록을 보여주고 `--yes` 없으면 확인한 뒤 `git merge -X subtree=<prefix> -X theirs` + `plugins/<repo>` 를 upstream 팁 트리로 맞춘 병합 커밋 1개(트리 일치 검증), ours 는 충돌 hunk 를 모노레포 쪽으로. `--plugin-test`(opt-in, upstream 코드를 실행) 면 병합 후 `package.json` test 를 실행(300초 제한, 실패는 경고만). `skills-sync --upstream-status` 는 읽기 전용 표(행마다 "upstream N커밋 앞섬 (status)" / "up-to-date" / "fetch failed — 확인 불가")만 출력하고 끝난다 · #2573: 서브커맨드 `skills-sync upstream`(= `--upstream-status`), `skills-sync upstream pull <repo>..`(= `--only subtree-pull --plugin <repo>,..`), `skills-sync upstream pull [--all]`(= `--only subtree-pull --all-plugins`, manifest 밖 폴더 포함; #2588: repo·`--plugin` 없는 `upstream pull` 은 `--all` 과 같고, 빈 `<repo>` 인자는 exit 2). `--plugin` 으로 좁힌 `--status` 의 병합 명령은 repo 이름을 붙인다. `--adopt` = `--on-conflict upstream`, `--keep-local` = `--on-conflict ours`. 상태 표는 "로컬 전용 변경 N개"(`plugins/<repo>` 안의 파일 — 채택은 폴더 전체를 바꾸므로 `.claude-plugin/plugin.json` 등도 포함 — 중 마지막 upstream 반입 — HEAD 또는 split mirror 와의 merge-base — 이후 모노레포가 바꿨고 upstream 팁과 다른 파일, merge-base 가 없거나 비교가 실패하면 fail closed)를 표시하고 끝에 병합 명령과 `git -C <모노레포> push origin main` 안내(없으면 "모두 최신")를 출력한다. upstream 채택은 로컬 전용 변경이 있으면 `--yes` 로도 확인을 건너뛰지 않으며(비대화형이면 skip) `--force-adopt` 만 덮어쓴다. 병합 후 skills-sync 요약 끝에 push 안내 · #2582: 병합마다 `plugins/<repo>/.claude-plugin/marketplace.json` 의 `{name, description}` 을 루트 `.claude-plugin/marketplace.json` 과 비교(모노레포 `tests/marketplace-list.sh` 키, 둘 중 하나 없으면 skip) — 기본은 경고 + 요약 "Marketplace drift: N" + push 전 sync 안내만, `--sync-marketplace` 는 루트 entry 를 jq 로 갱신(description 교체, 누락 entry 추가 — `./` 는 github, 하위폴더는 git-subdir; 루트에만 있는 entry 는 삭제하지 않고 경고)하고 병합 위에 `chore(marketplace): sync <repo> with the merged upstream` 커밋 1개. 요약 digest 는 "upstream 병합 N plugin (커밋 C) / push 대기". `skills-sync upstream verify [--plugin <repo>[,..]]` 는 읽기 전용(fetch 만): push 여부, HEAD 의 CI run(`gh api .../actions/runs?head_sha=`, 0개면 지연 경고 + `gh workflow run validate`, 중복이면 workflow 별 최신 completed run 기준, 실패면 실패 job), mirror `<origin-owner>/<repo>` 의 plugin.json version 대조(plugin.json 없는 repo 는 skip); 하나라도 아니면 exit 1. 모노레포 repo·host 는 clone origin URL 에서 `lib/gh_host.sh` 로 유도 |
| 3/6 | `claude/setup.sh` | 계정 디렉토리 링크, 남은 평면 스킬 링크 정리 (스킬 자체는 플러그인으로 로드) |
| 4/6 | `claude/plugin/update-plugins.sh` | **플러그인 저장소** — marketplace clone 갱신 + 플러그인 version 갱신. 미등록인 마켓플레이스는 digest 의 `미등록 skip N` |
| 5/6 | `claude/plugin/restore.sh --all-accounts --check` | **읽기 전용 drift 점검** (전체 활성 계정) — 매니페스트에 있지만 설치되지 않은 marketplace/plugin, 계정에서 비활성인 plugin, 등록·묘비 결정이 없는 workspace marketplace를 `WARN:`으로 보고한다. 설치·파일 변경·`claude` 호출은 하지 않으며 drift면 exit 1(요약에서는 경고)이다. |
| 6/6 | `scripts/setup-skills-ssot.sh` | Codex / agy / OpenCode / Hermes 합성 + 작업 폴더 루트 라우터 링크 |

`skills-sync upstream sync [--push] [--plugin <repo>[,..]]`(#2604)는 미러 생산자 루프다(위 6단계를 실행하지 않는다). upstream 이 앞선 plugin 전부를 `--sync-marketplace` 로 병합하고, 로컬 전용 변경이 있는 plugin 은 skip 한다(`--adopt`·`--keep-local`·`--force-adopt` 를 명시하면 기존 충돌 규칙대로 진행). release 잡이 올린 `plugin.json` 의 version 만 다르면 로컬 전용 변경으로 보지 않고, 그 줄이 충돌하면 upstream 버전이 더 높을 때만 upstream 을 채택한다. `--push` 는 `gh` 로 모노레포를 조회할 수 없거나 origin 이 앞서 있거나 정책(`_gh_push_github_com_forbidden`)이 막으면 병합 전에, 루트 marketplace drift 가 남으면 push 전에 중단한다. push 한 커밋의 CI run 을 최대 `SKILLS_SYNC_VERIFY_TIMEOUT`초(기본 900) 기다린 뒤 `upstream verify` 와 같은 검사를 한다. 끝에 plugin 별 `upstream 버전 → 미러 버전` 과 병합/push/skip/실패 수를 출력하고, fetch·병합·push·검사 실패가 있으면 exit 1 이다(로컬 전용 변경 skip 은 실패가 아니다).
루트 파일 감지(#2619): 위 병합·상태·sync 실행은 upstream 모노레포(tracked `skills-monorepo.json` 의 repo, 항상 github.com)의 기본 브랜치를 fetch 해 subtree 밖 루트 경로(`.github/`, `scripts/`, `tests/`, `AGENTS.md`, `CLAUDE.md`)를 바꾼 커밋이 HEAD 에도 없고 확인 지점 이후에 있으면, 그 파일 중 HEAD 와 내용이 실제로 다른 것과 해당 커밋을 WARN 한다(#2621). 자동 병합은 하지 않으며 종료 코드도 바꾸지 않는다(fetch 실패도 WARN 만). `skills-sync upstream port-root [--file <path>].. [--yes]` 가 파일별 diff 를 보여주고 확인받은 파일을 upstream 내용으로 로컬 커밋한다(`--yes` 는 목록 전부, 로컬 수정도 덮어쓴다). 남은 파일이 없으면 확인 지점(모노레포 clone 의 `.git/skills-sync-root-synced`)을 자동 기록해 같은 커밋은 다시 경고하지 않는다. 포트하지 않을 변경은 `skills-sync upstream root-synced [<sha>]` 로 기록한다(생략하면 마지막으로 경고한 upstream 커밋). `upstream sync` 요약에도 남은 파일 수가 나온다. 확인 지점이 없거나 손상되면 전체 범위를 본다. clone 의 origin 이 upstream 모노레포 자신이면 검사하지 않는다(일반 pull 로 받는다).
`--restore` 는 소비자(이 PC 설치) 경로라 미러를 바꾸지 않는다. 대신 전체 실행의 요약 끝에 `미러 지연: <repo> 외 N개 — skills-sync upstream sync 로 갱신` 한 줄(병합만 하고 push 하지 않았으면 그 사실)을 출력한다(읽기 전용 `--status`, 종료 코드 불변).
`--restore`를 지정하면 설치가 필요한 PC에서만 4a `claude/plugin/restore.sh --all-accounts --skip-without-claude`를 update 전에 실행한다. 기본 실행은 설치하지 않고 5/6의 점검만 한다.
선택 설치·4/6·5/6 이 실패해도 이후 단계는 진행하고, 마지막에 그중 첫 비0 종료 코드로 끝난다.
`--dry-run` 이면 1/6·2/6·4/6·5/6 을 미리보기/점검으로만 실행하고, `--restore`를 함께 준 경우에만 설치 예정 항목도 출력한다. 3/6·6/6 은 건너뛴다. 설치는 update와 같은 `flock` 파일로 직렬화된다.
4a·5/6 은 전체 활성 계정(`CLAUDE_ENABLED_ACCOUNTS`, internal 은 `~/.claude` 하나)을 대상으로 한다(#2514). 플러그인 저장소는 계정끼리 공유하므로 설치는 첫 계정에서 한 번만 일어나고, 계정별인 `enabledPlugins` 는 나머지 계정에서 활성화만 한다. 계정에서 의도적으로 꺼 둔 매니페스트 플러그인도 다시 켜진다. 계정이 여럿이면 항목 끝에 `(<account>)` 를 붙인다. 루트 `./setup.sh` 의 plugins 스텝도 public/external 에서는 `--all-accounts` 로 복원한다(#2681). `restore.sh` 단독 실행의 기본 대상은 기본 계정 하나 그대로다.
출력은 기본 요약 모드(스텝당 1줄 + 변경 건수 digest, 경고/실패만 상세, 전체 로그는
`${TMPDIR:-/tmp}/skills-sync-*.log`, 경고/실패 시에만 경로 표시)이고, `-v` 또는 `SKILLS_SYNC_VERBOSE=1` 이면 전부 흘린다 (#2126).
`--only <step>` 은 한 스텝만 실행한다 (`clone`, `pull`, `subtree-pull`, `setup`, `restore-plugins`, `update-plugins`, `restore-check`, `ssot` — 예: `skills-sync --only restore-check`; 번호는 `1/1`). `--dry-run` 과 합성 스텝(`setup`, `ssot`)은 같이 쓸 수 없다.
인자는 시작 시(부작용 전) 검증한다 — 위 옵션과 git-pull-skills 옵션(`--all-branches`, `--target <dir>`) 외의 인자는 exit 2 로 끝나고, 스텝 이름(`skills-sync restore --check` 처럼)이면 `--only <step>` 을 안내한다. 하위 스크립트가 exit 2(사용법 오류)로 실패하면 힌트는 "인자 확인 — skills-sync -h" 다.
요약 끝의 `repo 갱신 N / 플러그인 갱신 M — ...` 줄은 두 수가 어긋나는 이유다: pull 됐지만 같은 이름 마켓플레이스의 플러그인 버전이 그대로인 repo(version bump 없음 — §5)와, pull 대상이 아닌 외부 마켓플레이스에서 갱신된 플러그인.
이 PC 에서 의도적으로 설치하지 않는 계약 항목은 `claude/plugin/removed.local.json` 묘비(`{"marketplaces":["x-skills"],"plugins":["x@x-skills"]}`)에 넣는다 — 5/6 점검이 `WARN:` 대신 `INFO: ... not installed on purpose` 로 보고하고, restore/update 도 건너뛴다. 나중에 설치하면 훅이 묘비를 지운다.
요약 모드는 stdout 이 tty 가 아니므로 하위 스크립트의 대화형 확인(예: `claude/setup.sh` 의 stale sudoers 정리)이 뜨지 않는다 — 필요하면 `-v` 로 실행.

작업 폴더 루트 라우터: `scripts/setup-skills-ssot.sh` 가 작업 폴더 루트(모노레포 레이아웃은
clone 루트, 그 외는 `${WORKSPACE_ROOT}`)의 `AGENTS.md`, `CLAUDE.md` 를
`claude/workspace/AGENTS.md` 로 심볼릭 링크한다 (작업 폴더는 dotfiles 밖이라 dotfiles 문서
체인이 세션에 들어오지 않기 때문). 저장소가 추적하는 파일은 경고 없이 info 한 줄만 남기고 그대로 두며 (#2537),
추적하지 않는 일반 파일이 이미 있으면 덮어쓰지 않고 경고만 한다.

## 4. 진단: "Claude 에 스킬이 안 보인다"

1. **버전 비교** — 소스 `<workspace>/<repo>/.claude-plugin/plugin.json` 의 `version` 과
   `~/.claude-shared/plugins/installed_plugins.json` 의 `"<plugin>@<mkt>"` 항목 `version`
   (그리고 `gitCommitSha`) 를 비교한다.
2. **캐시 확인** — `ls ~/.claude-shared/plugins/cache/<mkt>/<plugin>/<version>/skills/` 에
   해당 스킬 디렉토리가 있는지 본다.
3. **설치·갱신** — 기본 `skills-sync`는 drift만 경고하고 갱신한다. 누락 설치까지 하려면
   `skills-sync --restore`를 명시한다(설치 후 update). 미리보기는 `skills-sync --dry-run --restore`다.
   선택 설치가 실패하면 `skills-sync -v --restore`로 실패 항목을 보고 재실행한다 — 남은 항목만 다시 시도한다.
   `update-plugins` 의 `미등록 skip N` 이 남아 있으면 그 마켓플레이스가 매니페스트에 없거나
   묘비에 있다.
4. **세션 재시작** — 플러그인은 세션 시작 시 로드된다.

1에서 버전이 같은데 소스가 더 새롭다면 아래 §5 의 version bump 누락이다.

## 5. 버전 규칙 — 릴리스 시 version bump 필수

**규칙**: 스킬 repo 에서 Claude Code 사용자에게 반영돼야 하는 변경을 push 할 때는
`.claude-plugin/plugin.json` 과 `.claude-plugin/marketplace.json` 의 해당 플러그인
`version` 을 함께 올린다. version 이 같으면 `claude plugin update` 는 새 커밋을 가져오지
않는다.

**실험 (2026-10-13, Claude Code 2.1.296)** — 격리된 `CLAUDE_CONFIG_DIR` 과 로컬 git
마켓플레이스(`source: "./"`, plugin.json + marketplace.json 에 version, dEitY719 repo 와
같은 구조)로 관찰했다. 실제 repo 에 실험용 커밋을 push 하지 않으려는 대체 실험이다.

| 단계 | 커밋 | `claude plugin marketplace update` → `claude plugin update` 결과 |
|------|------|------------------------------------------------------------|
| 설치 | v1, version 0.1.0 | `cache/<mkt>/probe/0.1.0/` 생성, `gitCommitSha` = v1 |
| bump 없이 내용 변경 | v2, version 0.1.0 | `already at the latest version (0.1.0)` — 캐시 내용 v1 그대로, `gitCommitSha` 불변 |
| bump | v3, version 0.1.1 | `updated from 0.1.0 to 0.1.1` — `cache/<mkt>/probe/0.1.1/` 새로 생성, v3 내용 |

캐시 디렉토리와 갱신 판정이 모두 version 키라 bump 없는 커밋은 Claude Code 에 도달하지
않는다. 실제 사례(gh-flow 0.1.13 캐시 유지)도 같은 결과와 일치한다.
