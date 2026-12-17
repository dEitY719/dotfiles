<!--
Closes #<N> 키워드가 반드시 포함되어야 Project 보드의 Done 자동 전환이
동작합니다. 이슈를 완전히 해결하지 않는 PR은 Closes 대신 Refs 를 사용하세요.
상세는 docs/.ssot/github-project-board.md 를 참고하세요.
-->

## Summary
-

## Changes
-

## Verification Evidence (같은 SHA)
<!--
모든 검증은 아래 HEAD SHA에서 수행된 것이어야 한다. push로 SHA가 바뀌면
이전 증거는 STALE — 재실행 후 이 섹션을 갱신한다. 미실행(UNKNOWN)은
PASS가 아니다. 정책: docs/.ssot/issue-stage-contract.md
-->
- HEAD SHA: `<sha>`
- AC 매핑: AC-1 → (구현 위치/방법), AC-2 → (구현 위치/방법)
- [ ] Lint + UT/전체 게이트: `mise run lint` · `mise run pr-gate` PASS @ SHA
- [ ] 수동 검증: (근거 한 줄) 또는 `해당 없음` @ SHA
- [ ] Docs: 갱신 문서 목록 또는 `해당 없음` · `mise run lint-docs` PASS @ SHA

## Related
Closes #<N>
