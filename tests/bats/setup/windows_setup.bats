#!/usr/bin/env bats
# tests/bats/setup/windows_setup.bats
# Coverage for windows/setup.sh — idempotent Shift+Enter merge into Windows
# Terminal settings.json. WT_SETTINGS_FILE points it at a temp file.
# The VS Code tests stub cmd.exe, wslpath and winget.exe on PATH instead.

load '../test_helper'

WIN_SETUP="${_BATS_REAL_DOTFILES_ROOT}/windows/setup.sh"

setup() {
    setup_isolated_home
    export WT_SETTINGS_FILE="${TEST_TEMP_HOME}/settings.json"
}

teardown() {
    # A failed test can leave the read-only fixture behind; rm needs it back.
    chmod -R u+rwx "$TEST_TEMP_HOME" 2>/dev/null || true
    teardown_isolated_home
}

shift_enter_count() {
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sum(b.get("keys")=="shift+enter" for b in d["keybindings"]))' "$WT_SETTINGS_FILE"
}

bak_count() {
    find "$(dirname "$WT_SETTINGS_FILE")" -maxdepth 1 -name "$(basename "$WT_SETTINGS_FILE").bak-*" | wc -l
}

# Stdin becomes a sitecustomize module for the python3 that windows/setup.sh runs.
python_preload() {
    mkdir -p "${TEST_TEMP_HOME}/pylib"
    cat > "${TEST_TEMP_HOME}/pylib/sitecustomize.py"
    export PYTHONPATH="${TEST_TEMP_HOME}/pylib"
}

skip_if_root() {
    [ "$(id -u)" -ne 0 ] || skip "root ignores file permission bits"
}

@test "adds shift+enter sendInput ESC+CR once, idempotent on rerun" {
    printf '{"actions": [], "keybindings": [{"id": "Terminal.CopyToClipboard", "keys": "ctrl+c"}]}' > "$WT_SETTINGS_FILE"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(shift_enter_count)" = "1" ]
    python3 -c 'import json,sys; a=json.load(open(sys.argv[1]))["actions"][0]; assert a["command"]["input"]=="\x1b\r"' "$WT_SETTINGS_FILE"
    [ "$(bak_count)" = "1" ]

    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"이미 있음"* ]]
    [ "$(shift_enter_count)" = "1" ]
    [ "$(bak_count)" = "1" ]
}

# /mnt/c (9p) rejects utime, which shutil.copy2 calls after copying the bytes.
@test "binding is added on a filesystem that rejects utime (9p /mnt/c)" {
    python_preload <<'EOF'
import os


def _reject_utime(*args, **kwargs):
    raise PermissionError(1, "Operation not permitted")


os.utime = _reject_utime
EOF
    printf '{"actions": [], "keybindings": []}' > "$WT_SETTINGS_FILE"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"바인딩 추가"* ]]
    [ "$(shift_enter_count)" = "1" ]
    [ "$(bak_count)" = "1" ]
}

@test "existing user shift+enter binding is left untouched" {
    printf '{"keybindings": [{"id": "Mine", "keys": "shift+enter"}]}' > "$WT_SETTINGS_FILE"
    before=$(cat "$WT_SETTINGS_FILE")
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(cat "$WT_SETTINGS_FILE")" = "$before" ]
}

@test "unparseable JSONC soft-fails without touching the file" {
    printf '{ // comment\n "keybindings": [] }' > "$WT_SETTINGS_FILE"
    before=$(cat "$WT_SETTINGS_FILE")
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(cat "$WT_SETTINGS_FILE")" = "$before" ]
    [[ "$output" == *"JSON 파싱 실패"* ]]
    [[ "$output" == *"line 1"* ]]
    [[ "$output" != *"쓰기 실패"* ]]
    [ "$(bak_count)" = "0" ]
}

@test "unwritable file warns about permissions and leaves no .bak" {
    skip_if_root
    printf '{"keybindings": []}' > "$WT_SETTINGS_FILE"
    chmod 444 "$WT_SETTINGS_FILE"
    before=$(cat "$WT_SETTINGS_FILE")
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(cat "$WT_SETTINGS_FILE")" = "$before" ]
    [[ "$output" == *"쓰기 실패"* ]]
    [[ "$output" == *"Permission denied"* ]]
    [[ "$output" != *"JSON 파싱 실패"* ]]
    [ "$(bak_count)" = "0" ]
}

@test "unreadable file warns about permissions" {
    skip_if_root
    printf '{"keybindings": []}' > "$WT_SETTINGS_FILE"
    chmod 000 "$WT_SETTINGS_FILE"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"쓰기 실패"* ]]
    [[ "$output" == *"Permission denied"* ]]
    [ "$(bak_count)" = "0" ]
}

@test "read-only directory warns about permissions and keeps the file" {
    skip_if_root
    mkdir "${TEST_TEMP_HOME}/ro"
    export WT_SETTINGS_FILE="${TEST_TEMP_HOME}/ro/settings.json"
    printf '{"keybindings": []}' > "$WT_SETTINGS_FILE"
    before=$(cat "$WT_SETTINGS_FILE")
    chmod 555 "${TEST_TEMP_HOME}/ro"
    run bash "$WIN_SETUP"
    chmod 755 "${TEST_TEMP_HOME}/ro"
    [ "$status" -eq 0 ]
    [ "$(cat "$WT_SETTINGS_FILE")" = "$before" ]
    [[ "$output" == *"쓰기 실패"* ]]
    [ "$(bak_count)" = "0" ]
}

# A 1 KiB file-size limit fails the settings write partway: the .bak is then the
# only intact copy, so F-3's cleanup must not delete it.
@test "write failing partway keeps the .bak as the only intact copy" {
    python3 -c 'import json,sys; json.dump({"keybindings": [], "pad": "x" * 900}, open(sys.argv[1], "w"))' "$WT_SETTINGS_FILE"
    before=$(cat "$WT_SETTINGS_FILE")
    python_preload <<'EOF'
import resource

resource.setrlimit(resource.RLIMIT_FSIZE, (1024, resource.getrlimit(resource.RLIMIT_FSIZE)[1]))
EOF
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"쓰기 실패"* ]]
    [[ "$output" == *"backup kept"* ]]
    [ "$(bak_count)" = "1" ]
    [ "$(cat "${WT_SETTINGS_FILE}".bak-*)" = "$before" ]
}

@test "valid JSON of an unexpected shape soft-fails with the cause" {
    printf '[]' > "$WT_SETTINGS_FILE"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(cat "$WT_SETTINGS_FILE")" = "[]" ]
    [[ "$output" == *"AttributeError"* ]]
    [[ "$output" != *"JSON 파싱 실패"* ]]
    [[ "$output" != *"쓰기 실패"* ]]
    [ "$(bak_count)" = "0" ]
}

@test "missing settings.json is a skip, not an error" {
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ ! -e "$WT_SETTINGS_FILE" ]
}

# Serves a fake Meslo.zip over file://, stubs reg.exe and points the font dir at
# a temp directory, so no test touches the network or the real Windows fonts.
font_fixture() {
    export WT_FONT_DIR="${TEST_TEMP_HOME}/fonts"
    export WT_FONT_URL="file://${TEST_TEMP_HOME}/Meslo.zip"
    python3 - "${TEST_TEMP_HOME}/Meslo.zip" <<'EOF'
import sys, zipfile

with zipfile.ZipFile(sys.argv[1], "w") as z:
    for s in ("Regular", "Bold", "Italic", "BoldItalic"):
        z.writestr(f"MesloLGSNerdFontMono-{s}.ttf", s)
    z.writestr("MesloLGLNerdFont-Regular.ttf", "not wanted")
EOF
    WT_FONT_SHA256=$(sha256sum "${TEST_TEMP_HOME}/Meslo.zip" | cut -d' ' -f1)
    export WT_FONT_SHA256
    export WT_REG_CMD="${TEST_TEMP_HOME}/reg"
    printf '#!/bin/sh\necho "$*" >>"%s/reg.log"\n' "$TEST_TEMP_HOME" >"$WT_REG_CMD"
    chmod +x "$WT_REG_CMD"
}

font_face() {
    python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["profiles"]["defaults"].get("font",{}).get("face",""))' "$WT_SETTINGS_FILE"
}

@test "installs the four Mono fonts, registers them and sets the default face once" {
    font_fixture
    printf '{"profiles": {"defaults": {}, "list": []}}' >"$WT_SETTINGS_FILE"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(find "$WT_FONT_DIR" -name '*.ttf' | wc -l)" = "4" ]
    [ "$(grep -c 'CurrentVersion' "${TEST_TEMP_HOME}/reg.log")" = "4" ]
    [ "$(font_face)" = "MesloLGS Nerd Font Mono" ]
    [ "$(bak_count)" = "1" ]

    rm "${TEST_TEMP_HOME}/Meslo.zip" # installed fonts: no second download
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [[ "$output" != *"내려받기 실패"* ]]
    [ "$(bak_count)" = "1" ]
}

@test "a font face the user chose is left untouched" {
    font_fixture
    printf '{"profiles": {"defaults": {"font": {"face": "D2Coding"}}}}' >"$WT_SETTINGS_FILE"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(font_face)" = "D2Coding" ]
}

@test "checksum mismatch installs nothing and keeps the font setting" {
    font_fixture
    export WT_FONT_SHA256=0000
    printf '{"profiles": {"defaults": {}}}' >"$WT_SETTINGS_FILE"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"체크섬"* ]]
    [ ! -e "${TEST_TEMP_HOME}/reg.log" ]
    [ "$(font_face)" = "" ]
    [ "$(shift_enter_count)" = "1" ]
}

@test "failed download soft-fails and still binds shift+enter" {
    font_fixture
    rm "${TEST_TEMP_HOME}/Meslo.zip"
    printf '{"profiles": {"defaults": {}}}' >"$WT_SETTINGS_FILE"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"내려받기 실패"* ]]
    [ "$(font_face)" = "" ]
    [ "$(shift_enter_count)" = "1" ]
}

# Fakes the Windows side on a PATH without the real interop tools, so no test
# can reach the real winget.exe. No settings.json: VS Code must not depend on it.
vscode_fixture() {
    unset WT_SETTINGS_FILE
    export WIN="${TEST_TEMP_HOME}/홍길동"
    export CALLS="${TEST_TEMP_HOME}/calls.log"
    local bin="${TEST_TEMP_HOME}/bin"
    mkdir -p "$bin" "$WIN"
    : >"$CALLS"
    cat >"$bin/cmd.exe" <<'EOF'
#!/bin/sh
[ "$1" = /u ] || exit 1 # without /u the real one answers in the OEM code page
case "$3" in
*LOCALAPPDATA*) printf '%s\r\n' "$WIN/Local" ;;
*ProgramFiles*) printf '%s\r\n' "$WIN/Program Files" ;;
*USERPROFILE*) printf '%s\r\n' "$WIN/User" ;;
esac | iconv -f UTF-8 -t UTF-16LE
EOF
    printf '#!/bin/sh\nprintf "%%s\\n" "$2"\n' >"$bin/wslpath"
    cat >"$bin/code.stub" <<'EOF'
#!/bin/sh
echo "code $*" >>"$CALLS"
[ -z "${CODE_FAIL-}" ] || { echo "offline"; exit 1; }
mkdir -p "$WIN/User/.vscode/extensions/ms-vscode-remote.remote-wsl-0.99.0"
EOF
    cat >"$bin/winget.exe" <<'EOF'
#!/bin/sh
echo "winget $*" >>"$CALLS"
[ -z "${WINGET_FAIL-}" ] || { printf 'blocked by policy\r\n'; exit 1; }
mkdir -p "$WIN/Local/Programs/Microsoft VS Code/bin"
cp "${0%/*}/code.stub" "$WIN/Local/Programs/Microsoft VS Code/bin/code"
EOF
    chmod +x "$bin"/*
    export PATH="$bin:/usr/bin:/bin"
}

fake_vscode() {
    mkdir -p "$1/Microsoft VS Code/bin"
    cp "${TEST_TEMP_HOME}/bin/code.stub" "$1/Microsoft VS Code/bin/code"
}

@test "installs VS Code with winget and the WSL extension once" {
    vscode_fixture
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    expected="winget install --id Microsoft.VisualStudioCode -e --source winget --scope user --silent --accept-source-agreements --accept-package-agreements
code --install-extension ms-vscode-remote.remote-wsl"
    [ "$(cat "$CALLS")" = "$expected" ]

    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(cat "$CALLS")" = "$expected" ]
}

@test "VS Code in the user or system scope is not reinstalled, only the extension is added" {
    vscode_fixture
    for scope in "Local/Programs" "Program Files"; do
        rm -rf "$WIN"
        : >"$CALLS"
        fake_vscode "$WIN/$scope"
        run bash "$WIN_SETUP"
        [ "$status" -eq 0 ]
        [ "$(cat "$CALLS")" = "code --install-extension ms-vscode-remote.remote-wsl" ]
    done
}

@test "remote-wsl-recommender does not count as the WSL extension" {
    vscode_fixture
    fake_vscode "$WIN/Program Files"
    mkdir -p "$WIN/User/.vscode/extensions/ms-vscode-remote.remote-wsl-recommender-0.0.19"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(cat "$CALLS")" = "code --install-extension ms-vscode-remote.remote-wsl" ]
}

@test "VS Code in a custom folder on PATH is not reinstalled" {
    vscode_fixture
    fake_vscode "$WIN/Tools"
    : >"$WIN/Tools/Microsoft VS Code/Code.exe"
    export PATH="$WIN/Tools/Microsoft VS Code/bin:$PATH"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(cat "$CALLS")" = "code --install-extension ms-vscode-remote.remote-wsl" ]
}

@test "an uninstalled WSL extension folder listed in .obsolete is reinstalled" {
    vscode_fixture
    fake_vscode "$WIN/Program Files"
    local ext="$WIN/User/.vscode/extensions"
    mkdir -p "$ext/ms-vscode-remote.remote-wsl-0.98.0"
    printf '{"ms-vscode-remote.remote-wsl-0.98.0":true}' >"$ext/.obsolete"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [ "$(cat "$CALLS")" = "code --install-extension ms-vscode-remote.remote-wsl" ]
}

@test "missing winget warns and exits 0" {
    vscode_fixture
    rm "${TEST_TEMP_HOME}/bin/winget.exe"
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"winget.exe 없음"* ]]
    [ ! -s "$CALLS" ]
}

@test "failed winget install warns with its last line and exits 0" {
    vscode_fixture
    export WINGET_FAIL=1
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"VS Code 설치 실패"*"blocked by policy"* ]]
    [[ "$(cat "$CALLS")" != *"code "* ]]
}

@test "failed WSL extension install warns and exits 0" {
    vscode_fixture
    fake_vscode "$WIN/Program Files"
    export CODE_FAIL=1
    run bash "$WIN_SETUP"
    [ "$status" -eq 0 ]
    [[ "$output" == *"WSL 확장 설치 실패"*"offline"* ]]
}
