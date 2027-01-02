# freellmapi

> 자동 생성 문서입니다. 직접 편집하지 마세요 — 내용은 `shell-common/functions/freellmapi_help.sh` 의 row 함수가 SSOT 입니다.
> 재생성: `shell-common/tools/custom/gen_command_docs.sh --topic freellmapi --force`

## 호출

- Help 진입점: `freellmapi-help [section|--list|--all]`
- 통합 라우팅: `my-help freellmapi [section]`
- Alias: `freellmapi-help`

## 요약 (freellmapi-help)

- Usage: freellmapi-help [section|--list|--all]
- sections
    - install: port check | install.sh | ping
    - clients: claude | codex | opencode | hermes
    - trouble: port | TLS | guide
    - details: freellmapi-help <section>  (example: freellmapi-help clients)

## 섹션

### install

- **port check** — ss -ltn | grep ':3001' — Before install
- **install** — curl -fsSL https://freellmapi.co/install.sh | PORT=<PORT> bash — Default port 3001
- **ping** — curl -s http://127.0.0.1:<PORT>/api/ping — Health check
- **unified key** — env file 0600: ~/.config/freellmapi/env — Dashboard Keys page

### clients

- **claude** — npx freellmapi launch --url http://localhost:<PORT> — No credentials on disk
- **codex** — npx freellmapi launch-codex --url http://localhost:<PORT> — No config change
- **opencode** — opencode auth login — Never run setup-opencode in external mode
- **hermes** — ./hermes/freellmapi.sh [add|default] — Key from the env file

### trouble

- Port in use: change PORT in ~/freellmapi/.env, then docker compose up -d
- UNABLE_TO_VERIFY_LEAF_SIGNATURE: mount the corporate CA via docker-compose.override.yml
- Full guide: docs/guide/freellmapi.md

## 엣지케이스 / 의도된 동작

아직 정리된 항목이 없습니다. 소스 주석에만 있는 동작을 발견하면
`docs/guide/commands/.notes/freellmapi.md` 에 추가한 뒤 이 문서를 재생성하세요.

## 소스

- `shell-common/functions/freellmapi_help.sh`
- 인터페이스 규칙: `docs/.ssot/command-guidelines.md`
