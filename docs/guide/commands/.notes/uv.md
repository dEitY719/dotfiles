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
