---
name: Issue (AC 계약)
about: 검증 가능한 완료 조건(AC)·허용 경로·예산을 명시하는 Issue Stage 계약 템플릿
title: ""
labels: []
assignees: []
---

<!--
Issue Stage 계약 — Idea(Backlog) → Ready(AC 확정) → In progress → Done.
아래 AC/Scope가 채워지고 'AC 확정 기록'에 착수 승인이 남기 전까지
이 Issue는 구현 착수 대상이 아니다. 정책: docs/.ssot/issue-stage-contract.md
사소한 수정(오탈자, 문서 정리)은 Objective·AC-1 한 줄·'AC 확정 기록'만 남기고 나머지는 지워도 된다.
-->

## Objective
-
<!-- 무엇이 어떻게 달라지는지 동작 기준으로 적는다. 구현 방식은 적지 않는다. -->

## Scope
- 허용 경로/모듈:
- 제외:

## Acceptance Criteria
- [ ] AC-1:  — 검증: UT (`mise run test`)
- [ ] AC-2:  — 검증: 수동/스크립트
- [ ] AC-3: 관련 문서 갱신 — 검증: `mise run lint-docs` (해당 시)

## Dependencies
-

## Budget
<!-- 선택. 초과하면 범위를 확장하지 말고 이 Issue에 상황을 보고한다. -->
-

## AC 확정 기록 (Ready)
- [ ] 착수 승인: YYYY-MM-DD · 확정 리비전 `<commit SHA 또는 AC 확정 댓글 URL>` · 승인자(사람)
<!-- AC를 수정해야 하면 이전 줄을 남기고 새 줄을 append 한다 (재승인 추적용). -->
