# `.ssot` — Project Policy Single Source of Truth

이 디렉토리는 dotfiles 프로젝트의 **정책 SSOT**를 모은다.
일반 문서 디렉토리가 아니라 AGENTS.md 라우터들이 가리키는 정책 본문 저장소다.

## 원칙

- 한 정책당 한 파일. 다른 곳에서 같은 규칙을 다시 쓰지 않고 여기로 링크한다.
- AGENTS.md (root + nested)는 **얇은 라우터**다. 정책 요약 1–2줄 + `.ssot` 링크만 둔다.
- 결정 분석·검토 대기 문서는 SSOT가 아니다. `docs/archive/`로 이동한다.
- 실행 절차·셋업 순서는 SSOT가 아니다. `docs/guide/playbooks/`에 둔다.

## 인덱스

| 파일 | 정책 영역 |
|------|-----------|
| [`command-delivery-model.md`](./command-delivery-model.md) | 명령 전달 방식 (함수 vs PATH 실행파일) 결정 — step 0 가이드, 결정 트리 |
| [`command-guidelines.md`](./command-guidelines.md) | 명령어 / help 인터페이스, 출력 정책, row 함수 SSOT 패턴 |
| [`command-design-pattern.md`](./command-design-pattern.md) | dispatcher + private sub-function 구조, Type 2A/2B, passthrough 규칙, SOLID |
| [`env-vars.md`](./env-vars.md) | cross-skill / cross-tool env var 카탈로그 |
| [`github-project-board.md`](./github-project-board.md) | GitHub Project v2 보드 운영 규칙, closing keyword 정책 |
| [`discussions-policy.md`](./discussions-policy.md) | GitHub Discussions 카테고리·라우팅·변환 규약 |
| [`commit-message-standard.md`](./commit-message-standard.md) | 브랜치 명명·커밋 메시지·work_log 자동화 |
| [`local-test-policy.md`](./local-test-policy.md) | 테스트 실행 위치 정책 — push = 테스트 없음 (opt-in smoke), PR 생성 = `mise run pr-gate` 전체 테스트, CI = 비차단 전체 스위트 (이슈 #754, #2046, #2054), dEitY719/* repo 로컬 CI `scripts/ci.sh` |
| [`pc-environment.md`](./pc-environment.md) | 5개 PC 환경(internal/external/public) 인벤토리, `~/.dotfiles-setup-mode` 모드 스위치, 모드별 동기화·AI 태깅 규칙 |
| [`one-click-setup.md`](./one-click-setup.md) | `./setup.sh` 원클릭 멱등 수렴 원칙 — soft-fail, internal/external 양쪽 반영, 절대경로 금지 |
| [`skills-distribution.md`](./skills-distribution.md) | 스킬 배포 구조 — 작업 사본 vs Claude 플러그인 저장소, 모드별 저장소 위치, `skills-sync` 6단계, "Claude 에 스킬이 안 보인다" 진단, 릴리스 시 version bump 필수 (#2123) |
| [`issue-stage-contract.md`](./issue-stage-contract.md) | Issue Stage 계약 — AC 기반 Issue 템플릿, Ready = 'AC 확정 기록', 같은 SHA 검증 증거, 미실행 ≠ PASS (#2565) |
| [`shell-vs-python.md`](./shell-vs-python.md) | 셸 vs Python 경계 — Python 채택 기준, `tools/py/dotfiles_tools` 패키지·`tests/py` 위치, `cron_py` 호출 규약(stdin → stdout, exit 0/1/2), 이식 절차 (#2157) |

## 변경 절차

1. `.ssot/<file>.md`를 먼저 갱신한다.
2. 본문을 인용하던 AGENTS.md / CLAUDE.md / 스킬 reference 파일들이 여전히 정확한지 확인한다.
3. 새 정책을 추가한 경우 위 인덱스 표에 행을 추가한다.

## 관련 위치

- `docs/guide/playbooks/` — 정책 적용을 위한 실행 절차 (예: 칸반 보드 초기 셋업)
- `docs/archive/` — 더 이상 정책 SSOT가 아닌 결정 분석·검토 문서
- `docs/guide/learnings/` — PR/커밋에서 추출한 재사용 가능한 패턴 노트
- `${WORKSPACE_ROOT:-~/para/project/skills/plugins}/<repo>/skills/` — 스킬 SKILL.md / references (실행 가능한 워크플로우 SSOT, #1680 이후 dotfiles 밖)
