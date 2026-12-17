# Issue Stage Contract

이 문서는 dotfiles 의 **Issue 착수·PR 완료 판정 계약 SSOT** 다. Issue 에 검증
가능한 완료 조건(AC)을 먼저 확정하고, PR 은 같은 HEAD SHA 에서 얻은 증거로만
완료를 주장한다.

발효: 2026-12-17 (이슈 #2565). 적용 범위: 이 저장소(dotfiles)에 이 날짜 이후
등록되는 신규 Issue/PR. 기존 열린 Issue 는 소급하지 않는다. 다른 저장소에 심는 보드
셋업 예시(`docs/guide/playbooks/kanban-board-setup.md`)는 대상이 아니다.

출처: [msaltnet/issue-stage](https://github.com/msaltnet/issue-stage) 의
Issue-first · Evidence-first 운영 계약에서 개념만 차용한 **수동·최소 버전**이다.
Mission Mode(설계 게이트·야간 병렬 실행)와 상태 기계 자동화는 도입하지 않는다.

## 템플릿

- Issue: `.github/ISSUE_TEMPLATE/issue.md` — Objective / Scope / Acceptance
  Criteria / Dependencies / Budget / AC 확정 기록.
- PR: `.github/pull_request_template.md` — `Verification Evidence (같은 SHA)`
  섹션.
- 템플릿은 웹 UI 작성에만 자동 적용된다. 스킬이나 `gh ... --body` 로 본문을 직접
  만드는 경로는 템플릿을 거치지 않으므로, 스킬 동기화(아래 '후속') 전까지는 해당
  섹션을 손으로 채운다.

## 스테이지

| 스테이지 | 의미 | 기록 위치 | Project 보드 Issue 카드 |
|----------|------|-----------|-------------------------|
| Idea | 등록됨, AC 미확정 | Issue 본문 | `Backlog` |
| Ready | AC·Scope 확정, 착수 승인 | Issue 본문 'AC 확정 기록' 체크박스 | `Backlog` (컬럼 이동 없음) |
| In progress | 구현 중 | 보드 (스킬 경로는 자동, raw `git`/`gh` 는 수동) | `In progress` |
| Done | AC 전부 증거로 PASS, PR 머지 | PR 'Verification Evidence' | `Done` |

- 보드 상태와 자동 전환 규칙은 [`github-project-board.md`](./github-project-board.md)
  그대로다.
- 보드의 휴면 `Ready` 컬럼 활성화는 습관이 자리 잡은 뒤 별도 검토한다. 활성화하려면
  `_gh_project_status_sync` 호출부의 `--only-from` 가드 조정이 필요하다.
- 발효 이후 신규 Issue 중 AC 확정 기록이 비어 있는 것은 구현 착수 대상이 아니다.
  보드 자동 전환(`Backlog → In progress`)은 승인 여부를 확인하지 않는다 — 이 규칙은
  관행이며 강제 장치가 없다.
- 착수 승인자는 사람(저장소 소유자)이다. 에이전트는 스스로 승인하지 않는다. 확정
  리비전은 AC 를 확정한 시점의 커밋 SHA 또는 AC 확정 댓글 URL 로 남긴다.

## AC-ID 규약

- AC 는 `AC-1`, `AC-2`, ... 로 번호를 붙이고, 각 줄에 `— 검증: <방법>` 을 적는다.
  방법은 실행 가능하거나 관찰 가능해야 한다 (UT 명령, 스크립트, 수동 확인 절차).
- AC 를 수정하면 'AC 확정 기록' 의 이전 줄을 지우지 않고 새 승인 줄을 append 한다.
- 사소한 수정(오탈자, 문서 정리)은 Objective · AC-1 한 줄 · 'AC 확정 기록'만 남기고
  나머지(Scope, AC-2·AC-3, Budget 등)는 지워도 된다 — 템플릿이 마찰이 되어 버려지는
  것을 막는다. 'AC 확정 기록'은 축약해도 생략하지 않는다.
- Budget 을 초과하면 범위를 확장하지 말고 Issue 에 상황을 보고한다.

## 같은 SHA 규칙

- PR 의 모든 검증 증거(UT/전체 게이트, 수동, Docs)는 `Verification Evidence` 에
  적힌 **현재 HEAD SHA** 에서 수행된 것이어야 한다.
- push 로 HEAD SHA 가 바뀌면 이전 증거는 **STALE** 이다. 재실행 후 섹션을 갱신한다.
- AC 매핑은 AC-ID 마다 구현 위치/방법을 한 줄로 적는다.

## 미실행 ≠ PASS

- 실행하지 않은 검증은 **UNKNOWN** 이며 PASS 로 세지 않는다. 체크하지 않은 항목,
  `GH_PR_TEST_BYPASS=1` 로 건너뛴 `pr-gate` 도 UNKNOWN 이다.
- 완료 판정은 반복 횟수나 작성자·에이전트의 자기 평가가 아니라 AC 별 검증 증거로만 한다.

## 기존 게이트와의 관계

이 계약은 새 게이트가 아니라 **증거 기록 형식의 표준화**다. `mise run pr-gate`
([`local-test-policy.md`](./local-test-policy.md)), CI, merge 스킬 게이트는
바꾸지 않는다. 자동 강제(상태 기계, CI 에이전트)도 추가하지 않는다.

## 후속

- PR 본문 템플릿을 갖는 스킬(gh-pr:create 계열)의 `Test plan` 섹션 동기화 —
  스킬 marketplace repo 에서 처리한다.
- 이슈 생성 스킬이 신규 Issue 템플릿 구조를 따르도록 규약 갱신.
