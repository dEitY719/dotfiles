#!/bin/bash
# windows/setup.sh: VS Code + Windows Terminal font and settings.json tweaks (WSL only)
#
# PURPOSE: Bind Shift+Enter to send ESC+CR so Claude Code's TUI inserts a
#          newline instead of submitting. Windows Terminal sends a bare CR for
#          Shift+Enter by default, indistinguishable from Enter.
#          (Ctrl+Enter arrives as LF = ctrl+j, which claude/keybindings.json
#          deliberately binds to chat:sendNow — so Shift+Enter is the newline key.)
#          Also installs the Nerd Font the p10k prompt (nerdfont-v3) needs into
#          the Windows user account and makes it the Terminal default, so icons
#          do not render as replacement glyphs.
#          Also installs VS Code for Windows and its WSL extension, which the
#          `code` command in WSL needs. An existing VS Code is never upgraded.
# WHEN TO RUN: Via ./setup-extras.sh (do NOT run manually)
#
# settings.json is owned by Windows Terminal (it rewrites it from its GUI), so
# this is a one-time idempotent merge, not a symlink. An existing shift+enter
# binding or default font face is left untouched. Soft-fail throughout: never
# abort the parent setup-extras.sh (set -e) — warn and move on.
#
# Test overrides: WT_SETTINGS_FILE, WT_FONT_DIR, WT_FONT_URL, WT_FONT_SHA256,
# WT_REG_CMD. With WT_SETTINGS_FILE set, fonts are touched only if WT_FONT_DIR
# is set too, and the VS Code step is skipped.

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${_SCRIPT_DIR%/windows}/shell-common/tools/ux_lib/ux_lib.sh"

# WSL path of a Windows environment variable, e.g. LOCALAPPDATA. /u (UTF-16) because
# the default OEM code page (CP949) garbles a non-ASCII user name.
_wt_win_dir() {
	command -v cmd.exe >/dev/null 2>&1 && command -v wslpath >/dev/null 2>&1 || return 1
	local win
	win=$(cmd.exe /u /c "echo %$1%" 2>/dev/null | iconv -f UTF-16LE -t UTF-8 | tr -d '\r\n')
	[ -n "$win" ] || return 1
	wslpath -u "$win" 2>/dev/null
}

_wt_settings_file() {
	[ -n "${WT_SETTINGS_FILE-}" ] && { printf '%s\n' "$WT_SETTINGS_FILE"; return 0; }
	local appdata
	appdata=$(_wt_win_dir LOCALAPPDATA) || return 1
	printf '%s\n' "${appdata}/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json"
}

_WT_FONT_FACE="MesloLGS Nerd Font Mono"
_WT_FONT_PREFIX="MesloLGSNerdFontMono"
_WT_FONT_STYLES="Regular Bold Italic BoldItalic"
# Pinned release + checksum: bump both together.
_WT_FONT_URL="${WT_FONT_URL:-https://github.com/ryanoasis/nerd-fonts/releases/download/v3.5.1/Meslo.zip}"
_WT_FONT_SHA256="${WT_FONT_SHA256:-fb104893ecd8f57e8afacbc0a7086b42657120448d056d6093c728a9afb8e237}"

_wt_font_dir() {
	[ -n "${WT_FONT_DIR-}" ] && { printf '%s\n' "$WT_FONT_DIR"; return 0; }
	[ -z "${WT_SETTINGS_FILE-}" ] || return 1
	local appdata
	appdata=$(_wt_win_dir LOCALAPPDATA) || return 1
	printf '%s\n' "${appdata}/Microsoft/Windows/Fonts"
}

_wt_fonts_present() {
	local style
	for style in $_WT_FONT_STYLES; do
		[ -f "$1/${_WT_FONT_PREFIX}-${style}.ttf" ] || return 1
	done
}

# Download, verify and unpack the four files into $1. Warns and returns 1 on failure.
_wt_download_fonts() {
	local dir="$1" tmp rc=0
	tmp=$(mktemp -d) || return 1
	if ! curl -fsSL --connect-timeout 10 --max-time 300 -o "$tmp/font.zip" "$_WT_FONT_URL"; then
		ux_warning "Nerd Font 내려받기 실패 (네트워크/프록시 확인): $_WT_FONT_URL"
		rc=1
	elif ! printf '%s  %s\n' "$_WT_FONT_SHA256" "$tmp/font.zip" | sha256sum -c --status 2>/dev/null; then
		ux_warning "Nerd Font 체크섬 불일치 — 설치하지 않음: $_WT_FONT_URL"
		rc=1
	elif ! mkdir -p "$dir" || ! python3 - "$tmp/font.zip" "$dir" "$_WT_FONT_PREFIX" $_WT_FONT_STYLES <<'EOF'; then
import shutil, sys, zipfile

src, dest, prefix, *styles = sys.argv[1:]
with zipfile.ZipFile(src) as z:
    for style in styles:
        name = f"{prefix}-{style}.ttf"
        with z.open(name) as r, open(f"{dest}/{name}", "wb") as w:
            shutil.copyfileobj(r, w)
EOF
		ux_warning "Nerd Font 압축 해제 실패: $dir"
		rc=1
	fi
	rm -rf "$tmp"
	return "$rc"
}

# Returns 0 only when the font is installed and registered for this user.
_wt_install_font() {
	local dir style file win reg
	dir=$(_wt_font_dir) || return 1
	_wt_fonts_present "$dir" || _wt_download_fonts "$dir" || return 1
	reg="${WT_REG_CMD:-reg.exe}"
	for style in $_WT_FONT_STYLES; do
		file="$dir/${_WT_FONT_PREFIX}-${style}.ttf"
		win=$(wslpath -w "$file" 2>/dev/null) || win="$file"
		if ! "$reg" add 'HKCU\Software\Microsoft\Windows NT\CurrentVersion\Fonts' \
			/v "$_WT_FONT_FACE $style (TrueType)" /t REG_SZ /d "$win" /f >/dev/null 2>&1; then
			ux_warning "Nerd Font 레지스트리 등록 실패: $style"
			return 1
		fi
	done
	ux_success "Nerd Font 설치 확인: $_WT_FONT_FACE"
}

_WT_WSL_EXT="ms-vscode-remote.remote-wsl"

# Prints the `code` launcher under the first of the given parent directories that
# has one, else the Windows one on PATH (custom install folder).
_wt_find_code() {
	local parent code
	for parent in "$@"; do
		[ -f "$parent/Microsoft VS Code/bin/code" ] || continue
		printf '%s\n' "$parent/Microsoft VS Code/bin/code"
		return 0
	done
	code=$(command -v code) && [ -f "${code%/bin/code}/Code.exe" ] && printf '%s\n' "$code"
}

# VS Code lists uninstalled extension folders in .obsolete until it deletes them.
# [0-9] keeps remote-wsl-recommender from matching.
_wt_has_wsl_ext() {
	local ext="$1/.vscode/extensions" dir
	for dir in "$ext/$_WT_WSL_EXT"-[0-9]*; do
		[ -d "$dir" ] && ! grep -qsF "\"${dir##*/}\"" "$ext/.obsolete" && return 0
	done
	return 1
}

# Last non-blank line of a Windows tool's output (CR-separated progress included).
_wt_last_line() {
	printf '%s\n' "$1" | tr '\r' '\n' | grep -v '^[[:space:]]*$' | tail -n 1
}

_wt_setup_vscode() {
	local appdata programs profile code out
	if ! appdata=$(_wt_win_dir LOCALAPPDATA) || ! programs=$(_wt_win_dir ProgramFiles) ||
		! profile=$(_wt_win_dir USERPROFILE); then
		ux_info "WSL 아님 또는 Windows interop 불가 — VS Code 건너뜀"
		return 0
	fi

	if code=$(_wt_find_code "$appdata/Programs" "$programs"); then
		ux_info "VS Code 이미 있음 — 유지"
	elif ! command -v winget.exe >/dev/null 2>&1; then
		ux_warning "winget.exe 없음 — VS Code 를 직접 설치하세요: https://code.visualstudio.com"
		return 0
	else
		ux_info "VS Code 설치 중 (winget)"
		if ! out=$(winget.exe install --id Microsoft.VisualStudioCode -e --source winget --scope user \
			--silent --accept-source-agreements --accept-package-agreements </dev/null 2>&1); then
			ux_warning "VS Code 설치 실패 (네트워크/사내 정책 확인): $(_wt_last_line "$out")"
			return 0
		fi
		if ! code=$(_wt_find_code "$appdata/Programs" "$programs"); then
			ux_warning "VS Code 설치 경로를 찾지 못함 — 터미널을 다시 열고 ./setup-extras.sh 를 재실행하세요"
			return 0
		fi
		ux_success "VS Code 설치 완료 (새 터미널부터 code 명령 사용 가능)"
	fi

	# Look on disk instead of asking `code`: once the extension exists, `code` run
	# from WSL hands its arguments to the WSL-side server, not to Windows.
	if _wt_has_wsl_ext "$profile"; then
		ux_info "VS Code WSL 확장 이미 있음 — 유지"
	elif out=$("$code" --install-extension "$_WT_WSL_EXT" </dev/null 2>&1); then
		ux_success "VS Code WSL 확장 설치 완료: $_WT_WSL_EXT"
	else
		ux_warning "VS Code WSL 확장 설치 실패: $(_wt_last_line "$out")"
	fi
}

# Runs before the Terminal part, which exits early without a settings.json.
if [ -z "${WT_SETTINGS_FILE-}" ]; then
	ux_header "VS Code Setup"
	_wt_setup_vscode
fi

ux_header "Windows Terminal Setup"

WT_SETTINGS=$(_wt_settings_file) || { ux_info "WSL/Windows Terminal 아님 — 건너뜀"; exit 0; }
[ -f "$WT_SETTINGS" ] || { ux_info "Windows Terminal settings.json 없음 — 건너뜀: $WT_SETTINGS"; exit 0; }

# An empty face (install skipped or failed) leaves the font setting alone, so the
# Terminal never points at a font that is not there.
_face=""
if _wt_install_font; then _face="$_WT_FONT_FACE"; fi

# Exit codes: 0 = changed (stdout lists "key"/"font"), 3 = nothing to change, 4 = invalid JSON (e.g. JSONC comments),
# 5 = file I/O failure, other = unexpected. The python prints the cause on failure.
_rc=0
_msg=$(python3 - "$WT_SETTINGS" "$_face" 2>&1 <<'EOF'
import contextlib, json, os, shutil, sys, time
p, face = sys.argv[1], sys.argv[2]
try:
    with open(p, "rb") as f:
        raw = f.read()
except OSError as e:
    print(e)
    sys.exit(5)
try:
    d = json.loads(raw.decode("utf-8-sig"))
except ValueError as e:
    print(e)
    sys.exit(4)
binds = d.setdefault("keybindings", [])
changed = []
if not any(b.get("keys") == "shift+enter" for b in binds):
    aid = "User.sendInput.ShiftEnterNewline"
    d.setdefault("actions", []).append(
        {"command": {"action": "sendInput", "input": "\u001b\r"}, "id": aid})
    binds.append({"id": aid, "keys": "shift+enter"})
    changed.append("key")
if face:
    # Legacy "profiles": [...] has no defaults block; fontFace is the old key.
    profiles = d.setdefault("profiles", {})
    if isinstance(profiles, dict):
        defaults = profiles.setdefault("defaults", {})
        if not defaults.get("fontFace") and not defaults.get("font", {}).get("face"):
            defaults.setdefault("font", {})["face"] = face
            changed.append("font")
if not changed:
    sys.exit(3)
out = (json.dumps(d, indent=4, ensure_ascii=False) + "\n").encode("utf-8")
bak = p + time.strftime(".bak-%Y%m%d%H%M%S")
try:
    # copyfile, not copy2: /mnt/c (9p) rejects the utime that copy2 runs last.
    shutil.copyfile(p, bak)
    with open(p, "wb") as f:
        f.write(out)
except OSError as e:
    try:
        with open(p, "rb") as f:
            intact = f.read() == raw
    except OSError:
        intact = False
    if intact:
        with contextlib.suppress(OSError):
            os.unlink(bak)
        print(e)
    else:
        print(f"{e}; backup kept: {bak}")
    sys.exit(5)
print(" ".join(changed))
EOF
) || _rc=$?

_manual_hint="수동 추가: actions 에 sendInput \"\\u001b\\r\", keybindings 에 shift+enter"
case $_rc in
	0)
		case $_msg in
			*key*) ux_success "Shift+Enter → ESC+CR (Claude Code 줄바꿈) 바인딩 추가: $WT_SETTINGS" ;;
			*) ux_info "Shift+Enter 바인딩 이미 있음 — 유지" ;;
		esac
		case $_msg in
			*font*) ux_success "기본 글꼴 지정: $_face (Windows Terminal 을 모두 닫고 다시 여세요)" ;;
		esac
		;;
	3) ux_info "Shift+Enter 바인딩 이미 있음, 글꼴 설정 유지" ;;
	4) ux_warning "Windows Terminal settings.json JSON 파싱 실패 (주석 포함 JSONC 등): ${_msg##*$'\n'}. $_manual_hint" ;;
	5) ux_warning "Windows Terminal settings.json 파일 읽기/쓰기 실패 (권한 등): ${_msg##*$'\n'}. $_manual_hint" ;;
	*) ux_warning "Windows Terminal settings.json 수정 실패 (rc=$_rc): ${_msg##*$'\n'}. $_manual_hint" ;;
esac
exit 0
