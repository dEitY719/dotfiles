# FreeLLMAPI 수동 설치·클라이언트 연결

무료 LLM 티어를 OpenAI 호환 엔드포인트 하나로 묶는 셀프호스트 라우터 [FreeLLMAPI](https://github.com/tashfeenahmed/freellmapi) 를 PC 마다 손으로 설치하는 절차 (#2416). `./setup.sh` 는 설치하지 않는다.

- 출처는 `github.com/tashfeenahmed/freellmapi` 와 `freellmapi.co` 만 쓴다. 같은 이름의 fork 를 쓰지 않는다.
- **비밀값·사내 코드는 보내지 않는다.** 무료 제공업체는 프롬프트를 학습·로그에 쓸 수 있다고 가정한다.
- `<PORT>` 의 기본값은 `3001` 이다. 아래 모든 URL 에서 실제 포트로 바꾼다.

## 선행 조건

- Docker (compose 플러그인 포함), Node 20+ / `npx`, 인터넷
- 연결할 클라이언트 (Claude Code, opencode, Codex, Hermes) 는 먼저 설치한다
- 제공업체 무료 키 1개 이상 ([Google AI Studio](https://aistudio.google.com/apikey), [Groq](https://console.groq.com/keys) 등)

## 1. 설치

포트를 먼저 확인한다. karakeep 컨테이너가 있는 PC 는 3001 이 이미 사용 중이다.

```bash
ss -ltn | grep ':3001' && echo "3001 사용 중 -> PORT 변경" || echo "3001 free"
curl -fsSL https://freellmapi.co/install.sh            # 실행 전 내용 확인
curl -fsSL https://freellmapi.co/install.sh | bash
curl -fsSL https://freellmapi.co/install.sh | PORT=3002 bash   # 3001 사용 중일 때
```

환경변수는 `curl` 이 아니라 `bash` 쪽에 붙인다 (`FREELLMAPI_DIR`, `PORT`, `HOST_BIND`). 설치 위치는 기본 `~/freellmapi` 이고, 재실행해도 `.env` (암호화 키) 는 보존되며 `docker-compose.yml` 은 다시 쓰인다.

```bash
curl -s http://127.0.0.1:<PORT>/api/ping
ss -ltn | grep ':<PORT>'        # 127.0.0.1 에만 바인딩돼야 한다 (0.0.0.0 이면 HOST_BIND 확인)
```

## 2. 키 등록

1. 브라우저에서 `http://localhost:<PORT>` 를 열고 계정을 만든다.
2. **Keys** 페이지에 제공업체 키를 등록한다. 상태가 `unchecked` 면 새로고침해 Healthy 인지 확인한다.
3. 같은 Keys 페이지의 **Unified API key** 탭에서 통합 키 `freellmapi-...` 를 복사한다.

| 키 | 누가 쓰나 |
|----|-----------|
| 제공업체 키 (Google, Groq 등) | FreeLLMAPI 서버가 제공업체에 요청할 때 |
| 통합 키 `freellmapi-...` | 클라이언트가 FreeLLMAPI 에 접속할 때. 클라이언트는 이것 하나만 안다 |

## 3. 비밀값 보관

| 값 | 보관 |
|----|------|
| 제공업체 키 | dotfiles `.enc.env` (`senv set <KEY> --stdin`). 다른 PC 는 `senv get <KEY>` 후 대시보드에 입력 |
| `ENCRYPTION_KEY` | `~/freellmapi/.env` (PC 별 자동 생성) 와 로컬 백업. 잃으면 제공업체 키를 다시 입력해야 한다 |
| 통합 키 | `~/.config/freellmapi/env` (설치마다 다르다) |

`~/freellmapi/.env` 에는 `ENCRYPTION_KEY`, `PORT`, `HOST_BIND` 만 둔다. 파일 전체가 컨테이너 환경변수로 주입되고, 라우터는 여기의 제공업체 키를 읽지 않는다.

통합 키 파일을 만든다 (키가 셸 히스토리와 화면에 남지 않는다).

```bash
mkdir -p ~/.config/freellmapi
( umask 077; printf 'unified key: '; read -rs k; echo; printf 'FREELLMAPI_API_KEY=%s\n' "$k" > ~/.config/freellmapi/env )
stat -c '%a' ~/.config/freellmapi/env      # 600
set -a; . ~/.config/freellmapi/env; set +a  # 아래 명령을 실행하는 셸에서
curl -s http://127.0.0.1:<PORT>/v1/models -H "Authorization: Bearer $FREELLMAPI_API_KEY"   # 200 + 모델 목록
```

## 4. 클라이언트 연결과 확인

Claude Code 의 URL 은 서버 루트, 나머지는 `/v1` 까지다. 아래 명령은 위의 `set -a` 를 한 셸에서 실행한다.

### Claude Code

```bash
npx freellmapi launch --url http://localhost:<PORT> -- -p "Say hello"
```

자격증명을 디스크에 쓰지 않는다. `setup-claude` 는 쓰지 않는다 (`claude/settings.json` 관리 체계와 충돌).

### Codex

```bash
npx freellmapi launch-codex --url http://localhost:<PORT> -- exec "Say hello"
```

`~/.codex/config.toml` 을 건드리지 않는다. 한 번 쓰고 말 때는 이것으로 충분하다.

#### Codex 전환 (구독 해지 후, #2423)

프로필은 별도 파일 `~/.codex/freellm.config.toml` 이다 (`codex -p <name>` 은 `$CODEX_HOME/<name>.config.toml` 을 겹쳐 읽는다). `setup-codex --profile` 은 쓰지 않는다. `config.toml` 안에 `[profiles.freellm]` 표를 쓰는 방식이다 (`--dry-run` 으로 확인, codex-cli 0.174.0 은 별도 파일을 읽는다).

```toml
model = "auto"
model_provider = "freellmapi"
model_context_window = 52428

[model_providers.freellmapi]
name = "FreeLLMAPI"
base_url = "http://localhost:<PORT>/v1"
wire_api = "responses"
env_key = "FREELLMAPI_API_KEY"
model_catalog_url = "http://localhost:<PORT>/v1/codex/models"
requires_openai_auth = false
```

`model_catalog_url` 이 없으면 `Model metadata for auto not found` 경고가 뜬다. `model_context_window` 는 `setup-codex --dry-run` 이 `auto` 에 골라 준 값이다.

통합 키는 config 파일에 넣지 않는다. Codex 가 시작할 때 읽는 `~/.codex/.env` (0600) 에 둔다 (3절의 키 파일이 있어야 한다. 기존 `.env` 가 있으면 덮어쓰지 말고 한 줄을 추가한다).

```bash
( umask 077; grep '^FREELLMAPI_API_KEY=' ~/.config/freellmapi/env >> ~/.codex/.env )
codex --profile freellm                                   # 무료 라우터
alias codex-free='codex --profile freellm'                # 원하면 *.local.sh 에 둔다
```

- 프로필 없는 `codex` 는 ChatGPT 로그인을 쓴다. 해지 후 이 PC 에서는 `The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account.` 로 실패했다.
- 기본값을 바꾸려면 위 파일의 `model`, `model_provider`, `[model_providers.freellmapi]` 를 `~/.codex/config.toml` 에 병합한다 (`model_provider` 는 최상위 키). `profile = "freellm"` 키는 더 이상 지원되지 않아 오류가 난다.
- `launch-codex` 는 `--url` 로 주소를 지정하고 키는 `FREELLMAPI_API_KEY` 환경변수에서 읽어 자식 프로세스에만 넘긴다. 모델명은 `claude-opus-4-5` 처럼 다르게 표시될 수 있고 라우터가 실제 모델을 고른다.
- 한계: 무료 모델은 구독 모델보다 코딩 성능이 낮을 수 있다. 짧은 프롬프트 1회에 약 8~14천 토큰을 썼다. skill 이 많으면 `Exceeded skills context budget` 경고와 함께 skill 설명이 잘린다. 제공업체의 429/503 은 라우터가 다음 모델로 넘기지만 지연이 생긴다.

### opencode

external 모드는 `opencode/opencode.json.external` 에 `freellmapi` provider 가 이미 있고 `~/.config/opencode/opencode.json` 이 그 파일의 symlink 다.

public 모드는 `./setup.sh` (또는 `install-opencode`) 가 `~/.config/opencode/opencode.json` 실파일에 키 없는 `freellmapi` provider (조각: `opencode/freellmapi.provider.json`) 만 병합한다. 기본 `model` 과 다른 provider 는 그대로다. 이미 `freellmapi` 가 있거나 JSON 으로 읽을 수 없는 파일 (주석 포함) 은 바꾸지 않는다. 주소는 병합 시점의 `FREELLMAPI_BASE_URL` 이 적용되며, 나중에 바꾸려면 그 provider 를 지우고 setup 을 다시 실행한다.

키 등록은 두 모드 모두 PC 마다 한 번이다.

```bash
opencode auth login        # freellmapi 에 통합 키 입력 (저장소 밖에 저장)
opencode                   # /models 에서 FreeLLMAPI > Auto 선택 후 한 프롬프트
```

**경고: external 모드에서 `setup-opencode` 를 `--dry-run` 없이 실행하지 않는다.** symlink 를 따라 tracked 파일에 통합 키를 평문으로 쓴다 (이 저장소는 public). 실행했다면 커밋 전에 `git status` 와 `git diff opencode/` 로 확인하고 되돌린다.

- 템플릿 포트는 `3002` 다. 포트가 다른 PC 는 `baseURL` 을 맞춰야 한다. public 모드와 Hermes 는 setup 전에 `~/.config/freellmapi/env` 에 `FREELLMAPI_BASE_URL=http://localhost:<PORT>/v1` (`/v1` 까지) 를 적는다.
- public 모드처럼 symlink 가 아닌 환경에서는 `npx freellmapi setup-opencode --url http://localhost:<PORT> --dry-run` 으로 diff 를 본 뒤 적용한다.

### Hermes

`hermes/setup.sh` 는 `~/.config/freellmapi/env` 에 통합 키가 있으면 `providers.freellmapi` 를 추가한다. 기본 provider 는 바꾸지 않는다. env 파일의 키 (와 `FREELLMAPI_BASE_URL` 이 있으면 주소) 는 실행할 때마다 다시 반영된다.

```bash
./hermes/freellmapi.sh add       # setup 을 다시 돌리지 않고 provider 만 추가
./hermes/freellmapi.sh default   # FreeLLMAPI 를 기본 모델로 (provider: custom, default: auto)
hermes -z "Say hello"
```

`HERMES_LLM_*` 값을 쓰는 PC 는 다음 `./hermes/setup.sh` 에서 그 값이 `base_url`/`api_key` 를 다시 덮는다. `model.default` 는 `auto` 로 남으므로, 그 엔드포인트에 `auto` 모델이 없으면 모델을 다시 지정해야 한다.

전체 모델 목록까지 넣는 upstream CLI 를 쓰려면 아래처럼 병합한다 (기본 모델이 바뀐다).

```bash
npx freellmapi setup-hermes --url http://localhost:<PORT> --api-key "$FREELLMAPI_API_KEY" --dry-run
npx freellmapi setup-hermes --url http://localhost:<PORT> --api-key "$FREELLMAPI_API_KEY"
```

키는 `~/.hermes/.env` (0600) 에, `config.yaml` 에는 `${FREELLMAPI_API_KEY}` 참조가 남는다. `--dry-run` 출력에는 키가 보일 수 있으니 공유하지 않는다.

## 문제 해결

### 포트 충돌 (`port is already allocated`)

```bash
docker ps --format '{{.Names}}\t{{.Ports}}' | grep 3001
ss -ltnp | grep ':3001'
ss -ltn | grep ':3002' || echo "3002 free"
sed -i 's/^PORT=3001$/PORT=3002/' ~/freellmapi/.env
cd ~/freellmapi && docker compose up -d
curl -s http://127.0.0.1:3002/api/ping
```

대시보드 주소와 모든 클라이언트 URL 의 포트도 함께 바꾼다.

### 사내 TLS 가로채기 (`UNABLE_TO_VERIFY_LEAF_SIGNATURE`)

컨테이너의 Node 는 호스트 인증서 저장소를 쓰지 않는다. 발급자를 확인한다.

```bash
echo | openssl s_client -connect api.groq.com:443 -servername api.groq.com 2>/dev/null | openssl x509 -noout -issuer
ls /usr/local/share/ca-certificates
```

`docker-compose.yml` 은 설치 스크립트가 다시 쓰므로 `~/freellmapi/docker-compose.override.yml` 을 따로 둔다 (`<CA>.crt` 는 위에서 확인한 파일명).

```yaml
services:
  freellmapi:
    environment:
      NODE_EXTRA_CA_CERTS: /certs/<CA>.crt
    volumes:
      - /usr/local/share/ca-certificates/<CA>.crt:/certs/<CA>.crt:ro
```

```bash
cd ~/freellmapi && docker compose up -d
docker compose exec -T freellmapi node -e "fetch('https://api.groq.com/openai/v1/models').then(r=>console.log('groq',r.status)).catch(e=>console.log('fail',e.cause?.code||e.message))"
```

`groq 401` 이 정상이다 (키 없는 호출). `403` 등 다른 HTTP 상태도 TLS 는 통과한 것이다. `fail ...` 이면 CA 설정을 다시 본다.

### 컨테이너에서만 접속 실패

```bash
cd ~/freellmapi && docker compose exec -T freellmapi node -e "fetch('https://generativelanguage.googleapis.com/').then(r=>console.log('ok',r.status)).catch(e=>console.log('fail',e.cause?.code||e.message))"
```

프록시가 필요하면 `PROXY_URL=socks5h://host.docker.internal:<port>` 를 설정한다. 프록시가 loopback 밖 연결을 받아야 한다 (Clash: `allow-lan: true`).

### 그 밖

| 증상 | 조치 |
|------|------|
| 설치 스크립트 다운로드 실패 | 네트워크·프록시 확인 |
| 사용 가능한 모델 없음 | 대시보드에 제공업체 키를 1개 이상 등록 |
| 클라이언트 인증 오류 | 3절의 통합 키 파일과 `set -a` 확인 |
| 무료 한도 소진·모델 폐지 | 라우터가 다음 제공업체로 넘긴다. 현황은 <https://freellmapi.co/models.html> |

한계: 업스트림은 개인 실험 용도라고 명시한다. 무료 설치판의 모델 카탈로그는 월간 스냅샷이다.
