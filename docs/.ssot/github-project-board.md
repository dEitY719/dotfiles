# GitHub Project 칸반 보드 워크플로우

## 목표

dotfiles 저장소의 모든 작업을 단일 칸반 보드에서 추적한다.
이 문서는 `dEitY719/dotfiles`의 GitHub Project v2 보드 운영 규칙의
SSOT이다.

## 적용 범위

- 저장소: `dEitY719/dotfiles` (repo-level project)
- 카드 종류: Issue와 PR 모두 (보드에서 함께 추적)
- **GitHub Discussions 는 보드에 포함하지 않는다** — Discussion 은
  to-do 가 아닌 forum 항목이므로 work-in-progress 추적 대상이 아니다
  (정책 SSOT: [`discussions-policy.md`](./discussions-policy.md)). `Auto-add to project` 워크플로우 필터는 `is:issue,pr` 만
  매칭하므로 Discussion 은 자동 추가되지 않는다.
- 자동화 수단: GitHub Projects v2 빌트인 워크플로우 + dotfiles 스킬 보정
- 관련 스킬: `gh-issue:create`, `gh-pr:create`, `gh-pr:merge`,
  `gh-pr:merge-emergency`, `gh-flow:issue`

> **스킬 이름 표기 (#1410 Phase 3, #1678)** — 이 문서는 스킬을 분리 후
> 플러그인 네임스페이스(`gh-issue:create`, `gh-pr:create`, `gh-flow:issue` …)로
> 적는다. dotfiles 의 `claude/skills/` 원본은 Phase 4 까지 그대로 남아 있고
> **옛 이름(`/gh-issue-create`, `/gh-pr`, `/gh-issue-flow` …)으로도 계속
> 호출된다** — `gh_flow.sh` · `avatar_issue_watcher.sh` 같은 운영 자동화가
> 아직 옛 슬래시 명령을 dispatch 하기 때문이다 (#1410 NF-1, D-12). 본문의
> `claude/skills/<dir>/` 경로는 그 원본을 가리키므로 옛 이름 그대로다.

차용 원본: `agent-toolbox`의 `.claude/workflow.md`와 `.claude/github-integration.md`.
dotfiles는 동일 원칙을 따르되 범위(단일 repo)와 자동화 수준(별도
Action 없음) 측면에서 최소화한 변형을 사용한다.

## 보드 구조

### Status 필드 옵션 (6개)

Status 필드는 아래 6개 옵션을 이 순서로 가진다:

`Backlog`, `Ready`, `In progress`, `In review`, `Approved`, `Done`.

### 카드 타입별 라이프사이클

같은 Status 필드를 공유하지만 Issue와 PR 카드가 실제로 방문하는
컬럼은 다르다 (2026-05-03 확정, issue #289).

- **Issue 카드 (3단계)**: `Backlog → In progress → Done`
- **PR 카드 (기본 4단계)**:
  `Backlog → In review → Approved → Done`.
  리뷰에서 `Changes requested`가 제출되면 `Code changes requested`
  워크플로우가 PR 카드를 `In progress`로 되돌린다 — 수정·재푸시
  후 `In review`로 수동 복귀시킨 뒤 이어서 `Approved → Done`
  으로 진행한다.
  단 `dEitY719/dotfiles` 에서는 `Approved` 가 **머지 전제조건이
  아니다** (#1513). 컬럼 자체는 남아 있고 `/gh-pr:approve` 로
  수동 기록할 수 있지만, `/gh-pr:merge` 는 보드 Status 를 읽지
  않으므로 카드가 `In review` 에 있어도 머지된다 — `Approved` 는
  이 저장소에서 강제성 없는 참고 표시다.

`Ready`는 두 카드 타입 모두 방문하지 않는다. 미래 확장(예:
"분석 완료·착수 대기" 단계가 필요해지는 시점) 여지로 남겨둔다.

### 컬럼별 의미

| 컬럼        | Issue 카드                                     | PR 카드                     |
|-------------|------------------------------------------------|-----------------------------|
| Backlog     | 신규 등록, 미착수                               | 신규 PR, 리뷰 시작 전        |
| Ready       | (사용 안 함)                                    | (사용 안 함)                 |
| In progress | 작업 중 (브랜치 생성, 커밋 진행) / 연결된 PR 오픈 | 리뷰 피드백 반영 중 (Changes requested 루프) |
| In review   | (사용 안 함 — Issue는 도달하지 않음, #289)       | 본인의 리뷰 대기             |
| Approved    | (사용 안 함 — Issue는 도달하지 않음)             | 리뷰 승인됨 — 작성자가 머지 여부를 판단하는 단계 (이 저장소에서는 머지 게이트 아님, #1513) |
| Done        | 연결된 PR 머지로 close됨                         | 머지 완료                   |

## 카드 정책 (Open Question #1 결정)

**결정: Issue와 PR 카드를 모두 등록한다 (Option B)**.
2026-04-24 Option A(Issue-only)에서 전환 — 운영자의 다른
Project 보드와 일관된 운영 방식 확보가 목적.

- 보드에는 Issue 카드와 PR 카드가 동시에 존재한다.
- Issue = 요구사항·상태의 SSOT, PR = 리뷰·머지 진행의 SSOT.
  각각 별도 카드로 보드에 노출된다.
- 1개 Issue에 여러 PR이 붙는 경우 각 PR이 별도 카드로 올라온다.
- 장점: PR 리뷰 단계(In review → Approved → Done)를 별도 도구
  없이 보드에서 직접 관찰·조작할 수 있고, `Code review approved`·
  `Pull request merged` 빌트인 워크플로우를 자연스럽게 활용한다.
- 트레이드오프: 카드 수가 대략 2배가 되고 Issue/PR이 중복
  노출된다. 혼잡을 감수하는 대신 투명성을 얻는 선택.
  필요 시 View를 분리(`Issues only`, `PRs only`)해 가시성을
  보완한다.

## 프로젝트 범위 (Open Question #2 결정)

**결정: repo-level project (`dEitY719/dotfiles` 전용)**.

- 사용자 레벨 프로젝트(`dEitY719` 소유)는 쓰지 않는다.
- 이유: dotfiles 자체에만 집중하는 좁은 스코프가 운영 부담이 적다.
  여러 저장소를 한 보드에서 추적할 필요가 생기면 그때
  user-level로 이전한다.

## Closing Keyword 강제 (Open Question #3 결정)

**결정: 두 가지 경로로 강제한다**.

1. **PR 템플릿** (`.github/pull_request_template.md`)에
   `Closes #` 자리표시자를 포함한다. 사람이 웹/CLI로 직접 PR을
   만들어도 템플릿이 채워진다.
2. **`gh-pr:create` 스킬의 PR 본문 템플릿**
   (`claude/skills/gh-pr/references/pr-body-template.md`)은 이슈
   번호가 해결된 경우 `## Related` 섹션에 `Closes #<N>` 줄을
   **반드시** 포함한다. 누락되면 Done 자동 전환이 끊긴다.

허용 키워드: `Closes #N` (기본) · `Fixes #N` (버그) ·
`Resolves #N` (기타 해결). GitHub은 세 키워드 모두 Issue 자동
종료를 트리거한다.

## 마이그레이션 범위 (Open Question #4 결정)

**결정: 신규 Issue부터 적용한다**.

- 보드 도입 시점 이후 생성되는 Issue만 자동으로 `Backlog`에
  추가된다 (Auto-add 워크플로우).
- 기존 열린 Issue는 필요 시 수동으로 보드에 추가한다
  (`gh project item-add`). 일괄 마이그레이션은 수행하지 않는다.

## 카드 생성 경로와 안전망 (#2727)

카드는 빌트인 `Auto-add to project` 가 만든다. 이 자동화는 `enabled` 인데도
카드를 만들지 않는 GHES 가 있어, `project-board-sync.yml` 의
`issues.opened` 스텝이 안전망으로 동작한다 (헬퍼 `_gh_project_add_backlog`).

- 카드가 없으면 생성하고 `Backlog` 로 둔다. Status 가 있는 카드는 건드리지 않는다.
  Status 가 빈 카드는 `Backlog` 로 채운다 (쓰기 실패 후 re-run 으로 복구).
- 이슈 카드만 대상이다. PR 카드는 생성하지 않는다.
- 대상 보드는 repository Actions variables 로 지정한다. 하나라도 비어 있으면
  notice 1줄 후 성공 종료한다.

  ```bash
  gh variable set PROJECT_BOARD_OWNER --repo <host>/<owner>/<repo> --body <project-owner>
  gh variable set PROJECT_BOARD_NUMBER --repo <host>/<owner>/<repo> --body <project-number>
  ```

- variables 가 설정된 저장소는 `PROJECT_BOARD_PAT` 도 필요하다. PAT 누락·401,
  Status 의 `Backlog` 옵션 부재, 생성 거부는 모두 빨간 run 이다.

## 자동 전환 규칙

GitHub Projects v2의 빌트인 워크플로우 10개 중 9개가 `enabled`
상태로 운영되고, `Auto-archive items`(#10)는 `disabled` 기본값에서
명시적으로 enable 해 Done 컬럼 정리용으로 활용한다. 카드 타입에
따라 영향 범위가 다르다.

### Status를 변경하는 워크플로우

| # | 워크플로우                     | 트리거                                            | 대상 카드 | Status          |
|---|--------------------------------|---------------------------------------------------|-----------|-----------------|
| 1 | `Auto-add to project`          | 필터(`is:issue,pr is:open` + repo `dotfiles`) 일치 | 둘 다     | —  (추가만)      |
| 2 | `Item added to project`        | 카드가 보드에 추가됨                                | 둘 다     | `Backlog`       |
| 3 | `Pull request linked to issue` | PR이 `Closes/Fixes/Resolves #N`으로 Issue 연결     | Issue     | `In review` (**비활성화 권장**, #289) |
| 4 | `Code review approved`         | PR에 Approve 리뷰 제출                            | PR        | `Approved`      |
| 5 | `Code changes requested`       | PR에 Changes requested 리뷰 제출                   | PR        | 선호 컬럼 (기본 `In progress`) |
| 6 | `Pull request merged`          | PR 머지                                           | PR        | `Done`          |
| 7 | `Item closed`                  | 카드 아이템이 close됨                               | 둘 다     | `Done`          |

### Status를 변경하지 않는 구조적 워크플로우

| #  | 워크플로우                          | 동작                                              |
|----|-------------------------------------|---------------------------------------------------|
| 8  | `Auto-close issue`                  | 부모 Issue의 모든 sub-issue가 close되면 부모를 auto-close |
| 9  | `Auto-add sub-issues to project`    | 부모 Issue가 보드에 있으면 sub-issue도 자동 추가      |
| 10 | `Auto-archive items`                | 필터 매칭 카드를 주기적으로 archive (Done 컬럼 정리용). 기본 `disabled` — 수동 enable 필요. dotfiles 채택 필터: `is:issue,pr is:closed updated:<@today-2d` |

### 자동 전환 규칙 (스킬 경유)

GitHub 빌트인이 커버하지 않거나 누락 시 보강해야 하는 네 전환은
dotfiles 의 스킬이 공용 헬퍼 `_gh_project_status_sync`
(`shell-common/lib/gh_project_status.sh`) 를 통해 자동화한다.
보드가 없는 repo (예: `dotfiles` 이외의 사이드 프로젝트) 에선 헬퍼가
`projectItems` 0건을 감지하고 조용히 no-op 하므로 추가 분기가 필요
없다.

- **Issue 카드 `Backlog → In progress`** (두 경로):
  1. `/gh-flow:issue` 워커 또는 `/gh-pr:commit` 단독 실행이 커밋 메시지에서
     `Closes|Fixes|Refs #N` 을 찾으면 자동 전환한다. `--only-from Backlog`
     가드가 적용되어 follow-up 커밋이 들어와도 상태를 되돌리지 않는다.
     raw `git commit` 경로에선 수동 이동.
  2. `/gh-pr:create` 또는 `project-board-sync.yml` (PR opened 이벤트) 가 PR 생성
     직후 `_gh_project_status_sync issue … "In progress" --only-from "Backlog,Ready,In review"` 를
     호출한다. 이는 GitHub 빌트인 `Pull request linked to issue` (#3) 가
     Issue 카드를 `In review` 로 잘못 이동시키는 것을 즉시 교정한다 (#289). 가드에
     `In review` 가 포함되어 있어 빌트인이 먼저 발화한 뒤에도 보정이 동작하며,
     `Done` 만은 가드에서 제외해 닫힌 Issue 가 재오픈된 PR 로 인해 역행하지 않는다
     (#309).
- **PR 카드 `Backlog → In review`**: `/gh-flow:issue` 워커 또는 `/gh-pr:create`
  단독 실행이 PR 생성 직후 자동 전환한다. raw `gh pr create` 로
  PR 을 만든 경우엔 수동 이동이 필요하다. `project-board-sync.yml` 의
  `pull_request.opened` 핸들러도 동일 동작을 수행하므로 어느 경로든
  수렴한다.
- **PR 카드 `In review → Approved`**: 사람이 명시적으로 승인 행위를
  했을 때만 전환된다 (#1350). 쓰기 주체는 아래 둘뿐이며, 스킬 중에서는
  `/gh-pr:approve` 가 유일한 소유자다.
  1. `/gh-pr:approve` 가 4a/4b (실제 `--approve`) 또는 self-PR
     `--self-record` 경로에서 전환한다. 1인 repo 에서는 GitHub 정책상
     PR 작성자가 자기 PR 을 Approve 할 수 없어 빌트인
     `Code review approved` 가 영원히 트리거되지 않는데,
     `--self-record` 가 그 갭을 사람의 명시적 호출로 메운다
     (#393 fail-closed 가드는 그 한 번의 호출에만 bypass).
     가드는 `--only-from "Backlog,In progress,In review"`.
  2. `project-board-sync.yml` 의 `pull_request_review.submitted` +
     `review.state == approved` 핸들러가 동일 전환을 수행한다. 복수
     리뷰어가 있는 repo 에서 외부 Approve 가 들어올 때도 동작한다.
     가드는 동일하게 `--only-from "Backlog,In progress,In review"`.
  두 경로의 `--only-from` 목록은 **의도적으로 동일**하다 (PR #1352
  리뷰). 같은 사람-승인 신호를 쓰는데 시작 컬럼 화이트리스트가
  다르면, 워크플로우 경로라면 통과했을 승격을 스킬 경로가 조용히
  거부한다. `Backlog`/`In progress` 를 포함하는 이유: 외부 Approve 는
  카드가 `In review` 로 옮겨지기 전에 도착할 수 있고, `Changes
  requested` 빌트인이 카드를 `In progress` 로 떨어뜨린 뒤 복귀가
  자동이 아닌 경로(수동 push, `/gh-resolve:ci-fail`, 전건 Declined
  인 reply 라운드)가 존재하기 때문이다. 그대로 두면 `/gh-pr:approve`
  가 승격을 거부해 정상 리뷰를 거친 PR 의 카드가 장부상 `In progress`
  에 잔류한다 (#1513 이전에는 여기에 더해 `gh-pr:merge` Step 2-B 가
  `Status != Approved` 로 fail-close 해 emergency 머지 경로로 밀려났다
  — 그 머지 게이트는 폐지됐다).
  어느 쪽이든 `Done` 은 `--only-from` 목록에 없으므로, 이미 머지된 PR
  에 잘못 호출되어도 카드가 역행하지 않는다 — `Done` 배제가 이 필터의
  실질적 방어 지점이다.
  `/gh-pr:reply` 는 이 전환을 하지 않는다. reply 답변과 `agy`/`codex`
  리뷰는 모두 `COMMENTED` 라 `reviewDecision` 을 바꾸지 않으므로,
  자동 전환은 BLOCKING 판정 PR 까지 `Approved` 로 올려보냈다 (PR #1349).
- **PR 카드 `Approved → Done`**: 두 갈래로 보정한다.
  - `/gh-pr:merge` / `/gh-pr:merge-emergency` 경유 머지: 스킬이 머지
    성공 직후 in-skill Step 4(a) 에서 직접 전환한다.
  - 웹 UI / 모바일 / raw `gh pr merge` 경유 머지 (#266): `project-board-sync.yml`
    이 `pull_request.closed && merged == true` 에 자동 fire 하여 동일
    헬퍼 (`_gh_project_status_sync pr <N> "Done" --repo <owner/repo>`) 를 호출한다. 즉
    머지 경로가 무엇이든 PR 카드는 `Done` 으로 수렴한다.

  GitHub Projects 빌트인 `Pull request merged` (#6) 는 enabled 이지만
  저장소·보드 설정 차이로 fire 가 누락되는 사례가 #265 머지에서
  관측되어 (#266) 위 두 보정 경로가 안전망 역할을 한다. 워크플로우는
  `secrets.PROJECT_BOARD_PAT` (project 스코프 PAT) 를 사용한다.
  미설정 처리는 fork 와 canonical 이 분기된다:
  - **Fork PR** (`head.repo.full_name != github.repository`): GitHub
    이 정책상 secrets 를 주입하지 않으므로 `::warning::` 만 남기고
    `exit 0` 으로 soft-skip — 외부 기여자가 빨간 CI 를 보지 않게 한다.
  - **Canonical PR** (same-repo): `::error::` 와 `gh secret set PROJECT_BOARD_PAT` 안내를 출력하고 `exit 1` 로 hard-fail. PR #290
    머지 후 PAT 미설정으로 워크플로가 silent no-op 한 상태가 #300
    까지 발견되지 못한 회귀 (#bug/1) 의 재발 방지 가드다.
  - **PAT 만료·거부** (`gh api user` 가 401): `::error::` 후 `exit 1`.
    동기화 헬퍼는 best-effort 라 401 이어도 run 이 green 으로 남기 때문이다
    (#2644). 401 이 아닌 ping 실패는 `::warning::` 만 남긴다.

  각 스텝은 `GH_HOST` 를 `GITHUB_SERVER_URL` 의 호스트로 고정하고 PAT 를
  `GH_ENTERPRISE_TOKEN` 으로도 넘긴다 — `gh` 는 GHES 호스트에 `GH_TOKEN` 을
  보내지 않는다 (#2644).
- **PR 카드 `In progress → In review` (재리뷰 요청 시)**:
  `Changes requested` 루프에서 수정·재푸시 후 리뷰가 다시 달리기를
  기대할 때 복귀시킨다. Projects v2 빌트인에는 이 전환이 없고, 스킬
  중에서는 두 곳만 자동화한다 — `/gh-pr:reply` Step 6.5 와
  `/gh-resolve:conflict` Step 5 이며, 둘 다
  `--only-from "In progress,Changes requested"` 로 호출하고
  **실제로 커밋을 push 했을 때만** 동작한다 (#591). 따라서 수동 push,
  `/gh-resolve:ci-fail`, 전건 Declined 인 reply 라운드에서는 카드가
  `In progress` 에 남으므로 **수동** 복귀가 필요하다. 이 갭 때문에
  `In review → Approved` 승격 가드가 `Backlog,In progress,In review`
  로 넓게 잡혀 있다 (위 항목 참조). 이 외의 PR 전환 (`→ Done`) 은
  빌트인 `Pull request merged` / `Item closed` 가 자동 처리한다.
- **Issue 카드 `In progress → Done` (PR-Closes 경로 보강)**:
  `/gh-pr:merge` 와 `project-board-sync.yml` 둘 다 머지 직후 PR 의
  `closingIssuesReferences` 를 순회하며 각 Issue 카드를 `Done` 으로
  강제 이동한다. 빌트인 `Item closed` 워크플로우는 best-effort delivery
  이므로 드물게 Status 업데이트 이벤트가 누락되어 Issue 카드가
  `In progress` 에 잔류하는 케이스가 있다 (#239 / #250). 본 보강
  전환은 그 갭을 메우며 `--only-from "Backlog,In progress,In review"`
  가드로 이미 `Done` 상태인 카드를 다시 건드리지 않는다 (`In review`
  는 Issue 가 그 상태에 도달하면 안 되지만 빌트인 교정이 늦은 경우를
  대비한 안전망). 머지 경로가 스킬이든 웹 UI 든 동일 헬퍼
  (`_gh_pr_closing_issue_numbers` + `_gh_project_status_sync`) 가
  호출되므로 동작이 수렴한다.

### 헬퍼의 대상 repo 해석 순서 (#1405)

`_gh_project_status_sync` / `_gh_project_status_query_current` 는 어느
repo 의 보드를 건드릴지 다음 순서로 정한다 (먼저 맞는 것이 이김):

1. `--repo <owner/repo>` 인자 (`_gh_project_status_query_current` 는 3번째
   위치 인자) — 호출자의 명시적 의도.
2. `$GH_REPO` — `gh` 자체의 override 변수. `HOST/OWNER/REPO` 형태도 허용.
3. `$TARGET_REPO` — `gh:*` 스킬들이 `[remote]` 인자에서 해소해 두는 관례.
4. `gh repo view --json owner,name` 자동 감지 (폴백).

명시 형태를 앞에 둔 이유: 맨 `gh repo view` 는 "git 의 origin 이 무엇인가"
가 아니라 "`gh repo set-default` 가 무엇을 골랐나" 를 답한다. 한 호스트가
여러 remote/repo 를 서빙하는 워크트리에서는 엉뚱한 repo 의 보드가 조용히
갱신될 수 있다. 명시로 넘긴 값이 형식에 안 맞으면 자동 감지로 흘러가지
않고 실패한다 — 오타가 다른 repo 재획득으로 가려지면 안 되기 때문이다.

`[remote]` 를 받는 스킬(`gh-pr:merge`, `gh-pr:reply`, `gh-pr:approve`,
`gh-resolve:conflict`, `gh-issue:implement`, `gh-issue:proceed`,
`gh-issue:discussion-convert`, `gh-verify:live` 등)은 Step 1 에서 해소한
`$TARGET_REPO` 를 `--repo` 로 명시해 넘긴다. `project-board-sync.yml` 과
`claude/hooks/post-gh-pr-create.sh` 는 `GH_REPO` 를 export 하므로 2번
규칙으로 이미 올바르다.

### 용어 교정 (2026-04-24)

이전 문서 리비전에서 "PR open (linked) → Issue In review" 전환을
"Workflows 페이지에 노출되지 않는 암묵적 훅"이라 기술했으나
**이는 오기**다. 해당 전환은 `Pull request linked to issue`
(위 표 #3)라는 명시적 워크플로우가 수행하며 Workflows 페이지에
정확히 노출된다. 2024년 UI 변경으로 `Auto-add to project`가
Status 세팅을 직접 하지 않게 된 이후, Status 세팅 책임은
`Item added to project`(#2) · `Pull request linked to issue`(#3)
등 각 이벤트 대응 워크플로우로 분산됐다.

## 보드 초기 셋업

한 번만 수행한다. `gh` 토큰에 `project` 스코프가 필요하다:

```bash
gh auth refresh -s project
```

1. 저장소 Project 생성:
   ```bash
   gh project create --owner dEitY719 --title "dotfiles"
   ```

2. 생성된 Project의 번호를 확인:
   ```bash
   gh project list --owner dEitY719
   ```

3. Status 필드에 아래 옵션을 이 순서로 추가
   (웹 UI가 가장 편함):
   `Backlog`, `Ready`, `In progress`, `In review`,
   `Approved`, `Done`.

4. 빌트인 워크플로우 설정 (Project > Workflows):
   신규 Project는 10개 워크플로우 중 9개가 `enabled`, `Auto-archive
   items`만 `disabled` 상태로 생성된다. 아래 Status 값·필터가
   올바른지 확인한다 (위 "자동 전환 규칙" 표와 동일).

   - `Auto-add to project`: repo 드롭다운에서 `dotfiles` 선택,
     필터 `is:issue,pr is:open`.
   - `Item added to project`: `issues` + `pull requests` 체크,
     Status=`Backlog`.
   - `Pull request linked to issue`: **비활성화 권장** (#289). Issue
     카드를 `In review` 로 이동시키지만 원하는 Issue 라이프사이클
     (`Backlog → In progress → Done`) 과 충돌한다. `project-board-sync.yml`
     의 `pull_request.opened` 핸들러가 즉시 `In progress` 로 교정하므로
     활성화 상태라도 최종 결과는 동일하지만, 비활성화하면 불필요한 왕복이
     없어진다.
   - `Code review approved`: Status=`Approved`.
   - `Code changes requested`: Status=`In progress` (기본값;
     선호 시 변경 가능).
   - `Pull request merged`: Status=`Done`.
   - `Item closed`: `issues` + `pull requests` 체크,
     Status=`Done`.
   - `Auto-close issue`, `Auto-add sub-issues to project`:
     Status를 건드리지 않는 구조적 워크플로우로 기본 설정 유지.
   - `Auto-archive items`: 수동 enable + 필터
     `is:issue,pr is:closed updated:<@today-2d` 입력 — Done 컬럼을
     그제 이전 분부터 자동 archive 하여 최근 2일분만 유지한다.

## 운영 상의 유의사항

- PR 본문에 `Closes #N`이 빠지면 머지 후에도 Issue가 열려 있고
  Issue 카드가 `Done`으로 가지 않는다 (PR 카드는 `Pull request
  merged`로 Done 이동). PR 템플릿과 `gh-pr:create` 스킬이 이를 방지하지만,
  사람이 수동으로 본문을 지울 경우를 대비해 머지 전에 한 번 더
  확인한다.
- Issue 카드의 `Backlog → In progress` 는 두 경로로 자동화된다:
  (1) `/gh-flow:issue` 워커 또는 `/gh-pr:commit` 이 커밋 메시지에서 `Closes|Fixes|Refs #N`
  을 감지할 때; (2) `/gh-pr:create` 또는 `project-board-sync.yml` 이 PR 생성 직후
  linked Issue 를 `In progress` 로 이동할 때 (#289). raw `git commit` 또는
  raw `gh pr create` 경로에선 수동 이동이 필요하다.
- PR 카드 `Backlog → In review` 는 dotfiles 스킬 (`/gh-flow:issue`,
  `/gh-pr:create`) 사용 시 자동, raw `gh pr create` 사용 시에만 수동이다.
  `In review → Approved` 는 사람이 `/gh-pr:approve` 를 명시적으로
  호출할 때만 일어난다 (#1350). 1인 repo 에서 self-approve 불가로
  빌트인 `Code review approved` 가 영원히 트리거되지 않는 갭은
  `/gh-pr:approve <N> --self-record` 가 메운다. `In progress → In
  review` (`Changes requested` 루프 탈출 시) 는 fix 커밋을 push 한
  `/gh-pr:reply` · `/gh-resolve:conflict` 에서만 자동이고, 그 밖의
  경로에서는 수동이다 — 그래서 `Approved` 승격 가드는 `In progress`
  도 시작 컬럼으로 받는다.
- 보드가 없는 repo 에서 `/gh-pr:create`, `/gh-pr:commit`, `/gh-pr:reply`,
  `/gh-pr:approve`, `/gh-pr:merge`, 또는 `/gh-pr:merge-emergency` 를
  실행하면 공용 헬퍼
  `_gh_project_status_sync` 가 `projectItems` 가 0건임을 자동
  감지하고 조용히 no-op 한다 (별도 분기 불필요).
- Projects v2 빌트인 워크플로우는 best-effort delivery 라 드물게
  Status 업데이트 이벤트가 누락된다. PR-Closes 경로 (PR 머지로 Issue
  가 auto-close 되는 경로) 는 `/gh-pr:merge` 의 Step 4 post-merge
  reconciliation 이 자동 보강한다. 그 외 경로 (수동 close, 다른 도구로
  close) 에서 Issue 카드가 `In review` 등에 잔류하면 카드를 수동으로
  `Done` 으로 옮긴다.
- 수동으로 카드를 옮긴 경우 다음 자동 이벤트가 상태를 덮어쓸
  수 있다. 특히 Issue 카드를 `Approved`로 옮겨도 `Item closed`가
  PR 머지 시점에 곧바로 `Done`으로 이동시키므로 의미가 없다
  (Issue는 설계상 `Approved`를 방문하지 않는다).
- Issue와 PR 카드가 보드에서 중복되어 보이는 현상은 Option B의
  의도된 결과다. 혼잡하다면 `Issues only` / `PRs only` View를
  분리해 관리한다.
- Project 보드 쿼리는 CLI로도 가능하다:
  ```bash
  gh project item-list <PROJECT_NUM> --owner dEitY719 --format json
  ```

## References

- 차용 원본: `agent-toolbox`의 `.claude/workflow.md` (60-68번 줄)와
  `.claude/github-integration.md` (Project 보드 상태 전환 정책).
- GitHub Projects v2 빌트인 워크플로우:
  <https://docs.github.com/en/issues/planning-and-tracking-with-projects/automating-your-project/using-the-built-in-automations>
- 관련 Issue: #169 (본 문서의 도입 근거).
- 관련 스킬:
  - `claude/skills/gh-issue-create/SKILL.md`
  - `claude/skills/gh-commit/SKILL.md`
  - `claude/skills/gh-pr/SKILL.md`
  - `claude/skills/gh-pr-reply/SKILL.md`
  - `claude/skills/gh-pr-approve/SKILL.md` (`Approved` 컬럼 단독 소유자, #1350)
  - `claude/skills/gh-pr-merge/SKILL.md`
  - `claude/skills/gh-issue-flow/SKILL.md`
- 관련 헬퍼: `shell-common/lib/gh_project_status.sh` (공용
  `_gh_project_status_sync` — `/gh-flow:issue`, `/gh-pr:create`, `/gh-pr:commit`,
  `/gh-pr:reply`, `/gh-pr:merge` 가 모두 호출). 대상 repo 해석 순서는
  위 "헬퍼의 대상 repo 해석 순서 (#1405)" 참고.
- 관련 템플릿: `.github/pull_request_template.md`.
