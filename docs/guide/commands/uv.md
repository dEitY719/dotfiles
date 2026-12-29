# uv

> 자동 생성 문서입니다. 직접 편집하지 마세요 — 내용은 `shell-common/functions/package_managers_help.sh` 의 row 함수가 SSOT 입니다.
> 재생성: `shell-common/tools/custom/gen_command_docs.sh --topic uv --force`

## 호출

- Help 진입점: `uv-help [section|--list|--all]`
- 통합 라우팅: `my-help uv [section]`
- Alias: `uv-help`

## 요약 (uv-help)

- Usage: uv-help [section|--list|--all]
- sections
    - sync: uvs | uvu | uvd | uv-install
    - lock: uvk | uvl | uvc | uvr
    - maintenance: uvcheck
    - recipes: --all-extras | backend dev | frontend dev
    - details: uv-help <section>  (example: uv-help recipes)

## 섹션

### sync

- **uvs** — uv sync — Sync env & prune (Prod)
- **uvu** — uv sync --upgrade — Upgrade deps
- **uvd** — uv sync --dev — Dev install
- **uv-install** — install script — Install UV tool

### lock

- **uvk** — uv lock — Refresh lockfile
- **uvl** — uv pip list — List packages
- **uvc** — uv pip compile — Export requirements
- **uvr** — uv pip sync — Sync from reqs

### maintenance

- **uvcheck** — uv pip check — Verify env

### recipes

- Install all extras: uv pip sync --all-extras
- Backend dev:      uv pip sync --extra backend --extra dev
- Frontend dev:     uv pip sync --extra frontend --extra dev

## 엣지케이스 / 의도된 동작

uv 의 registry 설정은 파일이 아니라 환경 변수로 온다 (#2495). 출처는
`shell-common/env/uv.sh`, 진단은 `check-uv` (`shell-common/tools/custom/check_uv.sh`).

- `internal` 모드에서만 `UV_SYSTEM_CERTS=1` 과 `UV_EXTRA_INDEX_URL` 을 export 한다. URL 은 gitignored
  `shell-common/env/internal.local.sh` 의 `DOTFILES_UV_EXTRA_INDEX_URL` 에서 읽고, 비었거나 placeholder 면
  export 하지 않는다. external/public 은 아무것도 export 하지 않는다. 이미 설정된 `UV_*` 는 유지한다.
- `internal` 모드는 같은 값의 `UV_NATIVE_TLS` 도 export 한다. uv 0.14 이상은 `UV_SYSTEM_CERTS` 만, 0.11 미만은
  `UV_NATIVE_TLS` 만 읽는다. `global-packages/setup.sh` 의 `--system-certs` 플래그는 이와 별개로 모든 모드에서 쓴다 (#2687).
- 환경 변수라서 프로젝트 `[tool.uv] extra-index-url` 보다 먼저 조회된다(예전 user `uv.toml` 은 나중이었다).
  `[[tool.uv.index]]` 는 전과 같이 프로젝트 쪽이 먼저다.
- `~/.config/uv/uv.toml` 은 더 이상 배포하지 않는다. 예전 dotfiles 링크가 남아 있으면 `check-uv files` 가
  `Drift` 로 경고하고 `./setup.sh` 가 정리한다. 직접 만든 파일이나 링크는 건드리지 않는다.
  internal PC 에서 URL 을 아직 옮기지 않았으면 살아 있는 예전 링크는 남긴다.
- `check-uv env` 는 현재 모드와 `UV_EXTRA_INDEX_URL` 이 맞는지 보여 준다.
- internal PC 이관 순서와 cron 등 비대화형 실행의 제약: `docs/.ssot/pc-environment.md` §6.

## 소스

- `shell-common/functions/package_managers_help.sh`
- 인터페이스 규칙: `docs/.ssot/command-guidelines.md`
