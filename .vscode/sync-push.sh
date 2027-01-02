#!/bin/bash
set -euo pipefail

# 스크립트 디렉토리
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_FILE="$SCRIPT_DIR/base.json"
KEYBINDINGS_FILE="$SCRIPT_DIR/keybindings.json"

# 색상 정의
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 헬퍼 함수
log_info() {
    echo -e "${BLUE}ℹ${NC}  $1"
}

log_success() {
    echo -e "${GREEN}✓${NC}  $1"
}

log_error() {
    echo -e "${RED}✗${NC}  $1" >&2
}

# 동일하면 skip, 다르면 backup→copy. target 없으면 backup 없이 copy.
copy_if_changed() {
    local src="$1" dst="$2" name
    name=$(basename "$dst")

    if [[ ! -f "$dst" ]]; then
        cp "$src" "$dst"
        log_success "${name} 복사 완료 (신규)"
        return 0
    fi

    if cmp -s "$src" "$dst" 2>/dev/null || diff -q "$src" "$dst" >/dev/null 2>&1; then
        log_info "${name} 변경 없음 — skip"
        return 0
    fi

    local backup
    backup="${dst}.backup.$(date +%Y%m%d_%H%M%S)"
    cp "$dst" "$backup"
    log_info "기존 ${name} 백업: $backup"
    cp "$src" "$dst"
    log_success "${name} 복사 완료"
}

# base.json 파일 확인
if [[ ! -f "$BASE_FILE" ]]; then
    log_error "base.json 파일을 찾을 수 없습니다: $BASE_FILE"
    exit 1
fi

# keybindings.json 파일 확인
if [[ ! -f "$KEYBINDINGS_FILE" ]]; then
    log_error "keybindings.json 파일을 찾을 수 없습니다: $KEYBINDINGS_FILE"
    exit 1
fi

# WSL 환경 감지 함수
is_wsl() {
    if [[ -f /proc/version ]] && grep -qi "microsoft\|wsl" /proc/version 2>/dev/null; then
        return 0
    fi
    if [[ -n "${WSL_DISTRO_NAME:-}" ]]; then
        return 0
    fi
    return 1
}

# OS별 VS Code 설정 경로 결정
if [[ "$OSTYPE" == "msys" || "$OSTYPE" == "cygwin" || "$OSTYPE" == "win32" ]]; then
    # Windows (Git Bash, MSYS2, Cygwin에서 실행됨)
    VSCODE_SETTINGS_PATH="$APPDATA/Code/User/settings.json"
elif is_wsl; then
    # 실행해 본다: interop 이 꺼지면 cmd.exe 가 PATH 에 있어도 실행되지 않는다 (#2687).
    # 아래 문구는 shell-common/lib/setup/entry.sh 의 _step_digest 가 읽는다.
    if ! cmd.exe /c exit >/dev/null 2>&1; then
        log_info "WSL 에서 cmd.exe 를 실행할 수 없습니다 (PATH 에 없거나 interop 비활성화) — VS Code 설정 동기화를 건너뜁니다"
        exit 0
    fi
    # WSL 환경: Windows의 VS Code 설정 경로 사용
    # Windows APPDATA 경로를 가져와서 WSL 경로로 변환
    # /u + iconv: cmd.exe 는 그냥 두면 UTF-8 이 아닌 OEM 코드 페이지로 써서 비 ASCII 사용자 이름이 깨진다 (#2742)
    WIN_APPDATA=$(cmd.exe /u /c "echo %APPDATA%" 2>/dev/null | iconv -f UTF-16LE -t UTF-8 | tr -d '\r') || WIN_APPDATA=""
    if [[ -n "$WIN_APPDATA" ]]; then
        WSL_APPDATA=$(wslpath "$WIN_APPDATA")
        VSCODE_SETTINGS_PATH="$WSL_APPDATA/Code/User/settings.json"
    else
        log_error "Windows APPDATA 경로를 가져올 수 없습니다"
        exit 1
    fi
elif [[ "$OSTYPE" == "darwin"* ]]; then
    # macOS
    VSCODE_SETTINGS_PATH="$HOME/Library/Application Support/Code/User/settings.json"
else
    # Linux (native)
    VSCODE_SETTINGS_PATH="$HOME/.config/Code/User/settings.json"
fi

log_info "Pushing .vscode/ → VS Code settings"
log_info "Target path: $VSCODE_SETTINGS_PATH"
echo ""

# 대상 디렉토리 확인
if [[ ! -d "$(dirname "$VSCODE_SETTINGS_PATH")" ]]; then
    # 쓰지 않는 PC 는 실패가 아니다 (#2343 F-9). 이 문구는 shell-common/lib/setup/entry.sh 의 _step_digest 가 읽는다.
    log_info "VS Code 설정 디렉토리가 없어 건너뜁니다"
    log_info "VS Code 를 설치했다면 한 번 실행한 후 다시 시도하세요"
    exit 0
fi

# VS Code 설정 파일들의 경로 결정
VSCODE_KEYBINDINGS_PATH="${VSCODE_SETTINGS_PATH%/*}/keybindings.json"

# settings.json: diff 가드 후 backup → copy
copy_if_changed "$BASE_FILE" "$VSCODE_SETTINGS_PATH"

# keybindings.json: diff 가드 후 backup → copy
copy_if_changed "$KEYBINDINGS_FILE" "$VSCODE_KEYBINDINGS_PATH"

echo ""
log_info "VS Code를 재시작하여 변경 사항을 적용하세요"
