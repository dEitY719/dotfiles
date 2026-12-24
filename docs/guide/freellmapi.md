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

`~/.codex/config.toml` 을 건드리지 않는다. `setup-codex` 는 쓰지 않는다.

### opencode

external 모드는 `opencode/opencode.json.external` 에 `freellmapi` provider 가 이미 있고 `~/.config/opencode/opencode.json` 이 그 파일의 symlink 다.

```bash
opencode auth login        # freellmapi 에 통합 키 입력 (저장소 밖에 저장)
opencode                   # /models 에서 FreeLLMAPI > Auto 선택 후 한 프롬프트
```

**경고: external 모드에서 `setup-opencode` 를 `--dry-run` 없이 실행하지 않는다.** symlink 를 따라 tracked 파일에 통합 키를 평문으로 쓴다 (이 저장소는 public). 실행했다면 커밋 전에 `git status` 와 `git diff opencode/` 로 확인하고 되돌린다.

- 템플릿 포트는 `3002` 다. 포트가 다른 PC 는 `baseURL` 을 맞춰야 한다.
- symlink 가 아닌 환경에서는 `npx freellmapi setup-opencode --url http://localhost:<PORT> --dry-run` 으로 diff 를 본 뒤 적용한다.

### Hermes

`hermes/setup.sh` 를 먼저 실행해 `~/.hermes/config.yaml` 을 만든 뒤 병합한다.

```bash
npx freellmapi setup-hermes --url http://localhost:<PORT> --api-key "$FREELLMAPI_API_KEY" --dry-run
npx freellmapi setup-hermes --url http://localhost:<PORT> --api-key "$FREELLMAPI_API_KEY"
hermes -z "Say hello"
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
