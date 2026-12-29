#!/usr/bin/env bash
# claude/plugin/restore.sh
#
# Reinstall Claude Code plugins/marketplaces from the dotfiles manifest.
# Public manifest (claude/plugin/{marketplaces,plugins}.json) is always
# restored. The private company/ nested repo is restored only when
# ~/.dotfiles-setup-mode == internal AND claude/plugin/company/.git exists
# (cloned there manually once — see the design doc).
#
# Default is add-only (backward compatible): SSOT items missing locally are
# added/installed, installed manifest plugins are enabled per account, and
# surplus local items are left untouched. "Missing" is
# read from the plugin store itself (known_marketplaces.json /
# installed_plugins.json, #2344), so a re-run with nothing missing or disabled makes no
# `claude` call at all and leaves the store files untouched. Any failed add or
# install is counted and makes the script exit 1 after the Summary block.
# Pass --sync to also PRUNE local marketplaces/plugins that are absent from
# the SSOT, making the local set exactly match the manifest (two-way sync).
#
# TARGET CONFIG DIR (#1103): raw `claude` installs into ~/.claude when
# CLAUDE_CONFIG_DIR is unset. In public/external (multi-account) mode the
# interactive `claude` wrapper (claude_yolo) routes to ~/.claude-<account>,
# so a plain `restore.sh` used to install into the WRONG dir and silently
# no-op for the account actually in use. This script now resolves the same
# account-routed config dir(s) and injects CLAUDE_CONFIG_DIR before every
# `claude plugin` call. See _target_config_dirs below.
#
# See docs/feature/superpowers-specs/2026-07-01-claude-plugin-manifest-design.md
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load UX library for semantic log colors (#1114). Cosmetic only — colors
# are emitted only to an interactive TTY, so piped/redirected/automation
# runs stay byte-plain for grep/snapshot consumers (#1116); a missing lib
# also falls back to plain. ux_lib.sh self-disables on
# NO_COLOR / TERM=dumb / DOTFILES_TEST_MODE as well.
UX_LIB="$SCRIPT_DIR/../../shell-common/tools/ux_lib/ux_lib.sh"
if [ -t 1 ] && [ -r "$UX_LIB" ]; then
	# shellcheck source=../../shell-common/tools/ux_lib/ux_lib.sh
	source "$UX_LIB"
else
	# Plain fallbacks print the bare message, byte-identical to the pre-#1937
	# raw echo output, so piped/automation consumers and bats see no change.
	ux_section() { printf '== %s ==\n' "$1"; }
	ux_success() { printf '%s\n' "$1"; }
	ux_error() { printf '%s\n' "$1" >&2; }
	ux_warning() { printf '%s\n' "$1"; }
	ux_info() { printf '%s\n' "$1"; }
	ux_bullet() { printf '  * %s\n' "$1"; }
fi

# The manifest reader (_claude_plugin_read_json_or) is shared with
# claude/plugin/reconcile.sh and claude/hooks/plugin-sync.sh, so it has a
# single home in shell-common (#1696). Resolved via $SHELL_COMMON rather than
# $SCRIPT_DIR because this script is also run from a copy that has no
# shell-common sibling (bats fixtures).
# shellcheck disable=SC1091
. "${SHELL_COMMON:-$HOME/dotfiles/shell-common}/lib/claude_plugin_manifest.sh" 2>/dev/null || true
# Setup-mode reader SSOT (#1810). Every shell-common convention is tried in
# turn rather than $SHELL_COMMON alone: a stale/wrong SHELL_COMMON must not
# silently demote an internal PC to public, which would skip the company/
# manifest without saying a word.
for _rsm_dir in "${SHELL_COMMON:-}" "${DOTFILES_ROOT:-}/shell-common" "$HOME/dotfiles/shell-common"; do
	if [ -r "${_rsm_dir}/util/setup_mode_read.sh" ]; then
		# shellcheck disable=SC1091
		. "${_rsm_dir}/util/setup_mode_read.sh"
		break
	fi
done

# Bootstrap fallback, NOT a second implementation to maintain in parallel.
# Until #1696 this script sourced nothing at all, precisely so that a
# half-installed tree (fresh PC mid-bootstrap — the situation restore.sh exists
# for) could still run it. Sourcing the shared helper must not weaken that, so
# an unreachable shell-common leaves the behavior exactly as it was. Behavior
# changes belong in shell-common/lib/claude_plugin_manifest.sh; this copy
# follows it.
if ! command -v _claude_plugin_read_json_or >/dev/null 2>&1; then
	_claude_plugin_read_json_or() {
		local out=""
		if [ -f "$1" ]; then
			out=$(jq -c '.' "$1" 2>/dev/null)
		fi
		if [ -n "$out" ]; then
			printf '%s' "$out"
		else
			printf '%s' "$2"
		fi
	}
fi

DRY_RUN=0
SYNC=0
CHECK=0
CHECK_RC=0
ALL_ACCOUNTS=0
USER_ACCOUNT=""
SKIP_NO_CLAUDE=0

_usage() {
	cat <<'EOF'
Usage: restore.sh [--user <account>|--all-accounts] [--sync] [--check] [--dry-run] [--skip-without-claude] [-h|--help]

  (no flags)        add-only 복원 — SSOT 에 있으나 플러그인 저장소에 없는 항목만 add/install
                    (누락이나 비활성이 없으면 claude 를 호출하지 않는다, 실패가 있으면 exit 1)
  --user <account>  이 계정의 config dir (~/.claude-<account>) 로 복원 (public/external 모드)
  --all-accounts    CLAUDE_ENABLED_ACCOUNTS 의 모든 계정 config dir 로 복원
  --sync            양방향 sync — 위에 더해, SSOT 에 없는 잉여 로컬 항목을 remove/uninstall
  --check           읽기 전용 drift 점검 — 누락 설치와 비활성 플러그인을 WARN 으로 보고
  --dry-run         실제 실행 없이 계획만 출력 (add + (--sync 시) prune 계획 모두)
  --skip-without-claude
                    claude CLI 또는 계정 plugins 경로가 없으면 오류 대신 건너뜀
                    (skills-sync 용, exit 0)
  -h, --help        이 도움말 출력 후 종료

대상 config dir (#1103):
  - internal 모드 → ~/.claude (단일 계정)
  - 그 외 모드    → ~/.claude-<account> (기본: ${CLAUDE_DEFAULT_ACCOUNT:-personal})
  raw `claude` 는 CLAUDE_CONFIG_DIR 미설정 시 ~/.claude 로 설치되므로, 멀티계정
  모드에서 실사용 계정에 반영되도록 대상 dir 을 명시 주입한다.

매니페스트 (#1685):
  - claude/plugin/{marketplaces,plugins}.json      (tracked) upstream 등록 계약
  - claude/plugin/{marketplaces,plugins}.local.json (gitignored) 이 PC 설치 상태
  복원 대상은 둘의 union 이며, --sync 의 keep-set 에도 둘 다 포함된다.
  매니페스트의 설치된 플러그인은 계정에서 비활성이면 다시 활성화한다.

잉여 정리 보호 장치:
  - source:directory 마켓플레이스(재현 불가한 머신 로컬)는 --sync 대상에서 제외
  - claude/plugin/.local-marketplaces.json (gitignored) 화이트리스트로 로컬
    수동 추가 항목 보호: {"marketplaces":["name",...],"plugins":["p@mp",...]}
EOF
}

while [ $# -gt 0 ]; do
	case "$1" in
	--dry-run) DRY_RUN=1 ;;
	--sync) SYNC=1 ;;
	--check) CHECK=1 ;;
	--all-accounts) ALL_ACCOUNTS=1 ;;
	--skip-without-claude) SKIP_NO_CLAUDE=1 ;;
	--user)
		shift
		[ $# -gt 0 ] || {
			ux_error "--user 다음에 계정 이름이 필요합니다."
			_usage >&2
			exit 2
		}
		USER_ACCOUNT="$1"
		;;
	--user=*) USER_ACCOUNT="${1#--user=}" ;;
	-h | --help | help)
		_usage
		exit 0
		;;
	*)
		ux_error "알 수 없는 인자: $1"
		_usage >&2
		exit 2
		;;
	esac
	shift
done

command -v jq >/dev/null 2>&1 || {
	ux_error "jq가 필요합니다."
	[ "$CHECK" -eq 1 ] && exit 3
	exit 1
}
# --dry-run only prints the plan — don't require the claude CLI for that,
# so this also works as a preview before clinstall, and so CI (which has
# no claude binary) can exercise --dry-run in tests without it.
if [ "$DRY_RUN" -eq 0 ] && [ "$CHECK" -eq 0 ]; then
	if ! command -v claude >/dev/null 2>&1; then
		# skills-sync must not fail on a PC that never installed claude
		# (same policy as update-plugins.sh); a direct run still errors.
		if [ "$SKIP_NO_CLAUDE" -eq 1 ]; then
			ux_warning "claude CLI 없음 — 플러그인 복원 건너뜀 (clinstall 후 재실행)"
			exit 0
		fi
		ux_error "claude CLI가 없습니다. 먼저 clinstall 하세요."
		exit 1
	fi
fi

# --- setup-mode + company gating (computed once) --------------------------
MODE=$(_dotfiles_setup_mode 2>/dev/null || echo "")
PRIV="$SCRIPT_DIR/company"
# COMPANY_ACTIVE gates BOTH the add pass and the --sync keep-set: the private
# manifest counts as SSOT (so its entries aren't pruned) only when it's a real,
# cloned repo on an internal PC. On external/public PCs it's out of scope and
# its entries are protected only by the directory-source rule / whitelist.
# Rule SSOT: _dotfiles_company_active (shell-common/util/setup_mode_read.sh,
# #2251). Unreachable shell-common (half-installed tree) => company inactive.
COMPANY_ACTIVE=0
if command -v _dotfiles_company_active >/dev/null 2>&1 && _dotfiles_company_active "$SCRIPT_DIR"; then
	COMPANY_ACTIVE=1
fi

# _valid_acct <name> — POSIX safe-identifier check mirroring
# _claude_resolve_account (shell-common/tools/custom/lib/claude_accounts_auth.sh):
# first char lowercase, rest [a-z0-9_-].
_valid_acct() {
	case "$1" in
	[a-z]*) ;;
	*) return 1 ;;
	esac
	case "$1" in
	*[!a-z0-9_-]*) return 1 ;;
	esac
	return 0
}

# _target_config_dirs — echo one target CLAUDE_CONFIG_DIR per line (#1103).
# Restore must install into the SAME dir the interactive `claude` wrapper
# (claude_yolo) uses, not the CLI default ~/.claude.
#   internal 모드              → ~/.claude
#   --all-accounts (그 외)     → 모든 CLAUDE_ENABLED_ACCOUNTS → ~/.claude-<a>
#   --user <a> / 기본 (그 외)  → ~/.claude-<account>
# Convention-based (~/.claude-<account>) mirrors _claude_resolve_account so a
# new account needs no code change here. Warnings go to stderr; only dir paths
# reach stdout so the caller can read them line by line.
_target_config_dirs() {
	if [ "$MODE" = "internal" ]; then
		echo "$HOME/.claude"
		return 0
	fi
	if [ "$ALL_ACCOUNTS" -eq 1 ]; then
		# Outside an initialized shell the list is unset: read the SSOT in a
		# subshell, because env/claude.sh also reassigns CLAUDE_DEFAULT_ACCOUNT.
		if [ -z "${CLAUDE_ENABLED_ACCOUNTS+x}" ] && [ -r "${_rsm_dir}/env/claude.sh" ]; then
			CLAUDE_ENABLED_ACCOUNTS=$(
				set +u
				SHELL_COMMON="$_rsm_dir"
				. "${_rsm_dir}/env/claude.sh" >/dev/null 2>&1
				printf '%s' "${CLAUDE_ENABLED_ACCOUNTS:-}"
			)
		fi
		_tcd_n=0
		# shellcheck disable=SC2086  # intentional word-split for POSIX list iteration
		for _tcd_a in ${CLAUDE_ENABLED_ACCOUNTS:-}; do
			_valid_acct "$_tcd_a" || continue
			echo "$HOME/.claude-$_tcd_a"
			_tcd_n=$((_tcd_n + 1))
		done
		if [ "$_tcd_n" -gt 0 ]; then
			return 0
		fi
		ux_warning "경고: --all-accounts 이나 CLAUDE_ENABLED_ACCOUNTS 가 비어 있음 — 기본 계정으로 폴백" >&2
	fi
	_tcd_acct="${USER_ACCOUNT:-${CLAUDE_DEFAULT_ACCOUNT:-personal}}"
	if _valid_acct "$_tcd_acct"; then
		echo "$HOME/.claude-$_tcd_acct"
		return 0
	fi
	ux_warning "경고: 계정 이름 '$_tcd_acct' 이 유효하지 않음 — ~/.claude 로 폴백 (#1103 주의)" >&2
	echo "$HOME/.claude"
	return 0
}

# --- tracked 등록 계약 + 머신 로컬 오버레이 (#1685) ------------------------
# 복원 대상은 언제나 tracked 등록 계약(`*.json`) 과 gitignored 머신 로컬
# 오버레이(`*.local.json`) 의 union 이다 — 훅이 쓰는 쪽은 오버레이뿐이므로 둘 중
# 하나만 봐서는 복원이 반쪽이 된다. 분리 이유는 claude/AGENTS.md 참고.

# 묘비 파일은 **스코프마다 따로**다 (PR #1695 라운드2, agy+codex BLOCKER).
# 하나를 전역으로 쓰면 공용에서 uninstall 한 이름이 같은 이름의 사내
# 마켓플레이스/플러그인까지 company/ 복원에서 조용히 지워 버린다 — 두 스코프는
# 이름공간을 공유하지 않으므로 삭제 이력도 공유하면 안 된다.
#
# 빈 스코프 dir 은 "묘비 없음" 이다 — _check_pass 가 묘비 적용 전 집합을 얻어
# 의도적 미설치 항목을 INFO 로 보일 때 쓴다.
_tombstone_for() { [ -z "$1" ] || printf '%s/removed.local.json' "$1"; }

# Merged {name: repo} map of tracked $1 + overlay $2, minus the tombstones in
# scope dir $3. Prints NOTHING when neither manifest exists, which is what lets
# the caller still emit the "manifest 없음 — 건너뜀" skip line for an absent scope.
#
# 키 충돌 시 **tracked 계약이 이긴다** (`$b * $a`, PR #1695 codex BLOCKER).
# 오버레이가 오른쪽이면 upstream 이 마켓플레이스 URL 을 고쳐도 낡은 로컬 값이
# 조용히 덮어써 버린다 — 훅이 새로 쓰는 오버레이에는 계약 키가 없지만, 계약에
# 등록되기 *전에* 쓰인 오버레이에는 남아 있다. 계약이 authority 다.
_merged_marketplaces() {
	[ -f "$1" ] || [ -f "$2" ] || return 0
	jq -n --argjson a "$(_claude_plugin_read_json_or "$1" '{}')" \
		--argjson b "$(_claude_plugin_read_json_or "$2" '{}')" \
		--argjson gone "$(_claude_plugin_read_json_or "$(_tombstone_for "$3")" '{}')" \
		'($b * $a) | with_entries(. as $e
			| select((($gone.marketplaces // []) | index($e.key)) | not))'
}

# Same for the plugins array: set union, de-duplicated, minus the tombstones.
# 마켓플레이스 묘비는 그 마켓플레이스의 플러그인까지 함께 지운다 (PR #1695
# 라운드2, agy+codex BLOCKER): `marketplace remove foo` 뒤에 `x@foo` 가 남아
# 있으면 restore.sh 가 방금 건너뛴 마켓플레이스에 플러그인 설치를 시도한다.
_merged_plugins() {
	[ -f "$1" ] || [ -f "$2" ] || return 0
	jq -n --argjson a "$(_claude_plugin_read_json_or "$1" '{"plugins":[]}')" \
		--argjson b "$(_claude_plugin_read_json_or "$2" '{"plugins":[]}')" \
		--argjson gone "$(_claude_plugin_read_json_or "$(_tombstone_for "$3")" '{}')" \
		'{plugins: ((($a.plugins // []) + ($b.plugins // []) | unique)
			- ($gone.plugins // [])
			| map(. as $p
				| select((($gone.marketplaces // [])
					| index($p | split("@") | last)) | not)))}'
}

# Merge once, not once per account: the inputs are repo-relative paths only,
# so `--all-accounts` would otherwise recompute an identical result N times.
# company/ has no overlay today — passing its (absent) overlay path anyway
# keeps every scope on the same code path instead of a "no overlay" sentinel.
# A malformed manifest cannot prove that the installation is complete.
if [ "$CHECK" -eq 1 ]; then
	_check_dirs=("$SCRIPT_DIR")
	[ "$COMPANY_ACTIVE" -eq 1 ] && _check_dirs+=("$PRIV")
	for _check_dir in "${_check_dirs[@]}"; do
		for _check_file in marketplaces.json marketplaces.local.json plugins.json plugins.local.json removed.local.json; do
			_check_path="$_check_dir/$_check_file"
			[ -e "$_check_path" ] || continue
			case "$_check_file" in
			marketplaces*) _check_filter='type == "object" and all(.[]; type == "string")' ;;
			plugins.json) _check_filter='type == "object" and has("plugins") and (.plugins | type == "array" and all(.[]; type == "string"))' ;;
			plugins.local.json) _check_filter='type == "object" and ((if has("plugins") then .plugins else [] end) | type == "array" and all(.[]; type == "string"))' ;;
			*) _check_filter='type == "object" and ((if has("plugins") then .plugins else [] end) | type == "array" and all(.[]; type == "string")) and ((if has("marketplaces") then .marketplaces else [] end) | type == "array" and all(.[]; type == "string"))' ;;
			esac
			if [ ! -s "$_check_path" ] || ! jq -se "length == 1 and (.[0] | ($_check_filter))" "$_check_path" >/dev/null 2>&1; then
				ux_error "매니페스트 파일을 읽을 수 없음: $_check_path"
				exit 3
			fi
		done
	done
fi

PUB_MP_JSON=$(_merged_marketplaces "$SCRIPT_DIR/marketplaces.json" "$SCRIPT_DIR/marketplaces.local.json" "$SCRIPT_DIR")
PUB_PL_JSON=$(_merged_plugins "$SCRIPT_DIR/plugins.json" "$SCRIPT_DIR/plugins.local.json" "$SCRIPT_DIR")
PRIV_MP_JSON=$(_merged_marketplaces "$PRIV/marketplaces.json" "$PRIV/marketplaces.local.json" "$PRIV")
PRIV_PL_JSON=$(_merged_plugins "$PRIV/plugins.json" "$PRIV/plugins.local.json" "$PRIV")

MP_ADDED=0
PL_INSTALLED=0
PL_ENABLED=0
PRESENT=0
FAILED=0
PERM_FAILED=0
PERM_FIXES=""
# " (<account>)" suffix for per-item lines, set by the driver only when several
# accounts are targeted (#2514); skills-sync shows those lines without the header.
ACCT_TAG=""
# --dry-run: what earlier accounts would have put in the store they share.
DRY_STORE=""
DRY_MPS=""
DRY_PLS=""

# _failure_kind <claude-output> — "permanent" when a re-run cannot fix it (bad
# schema, missing repo/plugin, name collision), else "transient" (#2453).
# Transient patterns win, so "auth failed ... not found" stays retryable; an
# unrecognized message is transient too, keeping the old re-run advice.
_failure_kind() {
	local o
	o=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
	case "$o" in
	*timeout* | *"timed out"* | *authenticat* | *unauthorized* | *credential* | *" 401"* | *" 403"* | \
		*"repository not found"* | *"permission denied"* | *"connection refused"* | \
		*"could not resolve"* | *network* | *econn* | *enotfound* | *"rate limit"* | *temporar*)
		echo transient
		;;
	*"invalid marketplace schema"* | *"not found"* | *conflict* | *collision*)
		echo permanent
		;;
	*) echo transient ;;
	esac
}

# _fail_permanent <msg> <item> <fix> — print the item and its exact fix command, no
# re-run advice; RESTORE_FAILURE_REPORT (set by skills-sync and setup.sh) gets a
# "permanent<TAB>item<TAB>fix" line so the caller can drop its own re-run hint.
_fail_permanent() {
	ux_error "  영구 실패: $1 — 재실행으로 해결되지 않음"
	ux_error "    조치: $3"
	FAILED=$((FAILED + 1))
	PERM_FAILED=$((PERM_FAILED + 1))
	_in_list "$3" "$PERM_FIXES" || PERM_FIXES="${PERM_FIXES}$3"$'\n'
	if [ -n "${RESTORE_FAILURE_REPORT:-}" ]; then
		printf 'permanent\t%s\t%s\n' "$2" "$3" >>"$RESTORE_FAILURE_REPORT"
	fi
}
# _fail_transient <msg> <item> — the retryable kind; keeps the re-run advice.
_fail_transient() {
	ux_error "  실패: $1"
	_count_transient "$2"
}
# _count_transient <item> — count and report a failure whose message is already out.
_count_transient() {
	FAILED=$((FAILED + 1))
	if [ -n "${RESTORE_FAILURE_REPORT:-}" ]; then
		printf 'transient\t%s\n' "$1" >>"$RESTORE_FAILURE_REPORT"
	fi
}

# _mp_source <repo> — what `marketplace add` gets: a bare owner/repo as its HTTPS
# URL, because a new PC has neither an SSH key nor GitHub's host key (#2668).
# claude records a URL as source "git"; plugin-sync.sh and reconcile.sh read it
# back as owner/repo (_claude_plugin_known_marketplaces, #2672). internal PCs keep
# owner/repo.
_mp_source() {
	if [ "$MODE" != internal ] && [[ "$1" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]]; then
		printf 'https://github.com/%s.git\n' "${1%.git}"
	else
		printf '%s\n' "$1"
	fi
}

# _add_marketplace <out-var> <repo> — add it; a transient HTTPS failure gets one retry.
_add_marketplace() {
	local src
	src=$(_mp_source "$2")
	_claude_run "$1" claude plugin marketplace add "$src" && return 0
	case "$src" in https://*) ;; *) return 1 ;; esac
	[ "$(_failure_kind "${!1}")" = transient ] || return 1
	ux_info "  재시도: $src"
	_claude_run "$1" claude plugin marketplace add "$src"
}

# _mp_fix <scope-label> <name> <repo> — the fix command for a marketplace that
# can never be added: company/ entries are fixed through skills-register (a
# .git-less https URL is re-registered with .git), public ones by manifest PR.
_mp_fix() {
	local u="$3"
	if [ "$1" != "사내 전용" ]; then
		printf 'claude/plugin/marketplaces.json(.local.json) 의 %s (%s) 수정 — upstream PR\n' "$2" "$3"
		return 0
	fi
	if command -v _claude_plugin_git_url >/dev/null 2>&1; then u=$(_claude_plugin_git_url "$3"); fi
	if [ "$u" != "$3" ]; then
		printf 'skills-register %s\n' "$u"
	else
		printf 'skills-register --remove %s\n' "$2"
	fi
}

# A here-string, not a pipe: grep -q exits at the first match, and under pipefail
# the writer's SIGPIPE (141) would read as "not in the list" (#2623).
_in_list() { grep -Fxq -- "$1" <<<"$2"; }

# _load_store — STORE_MPS / STORE_PLS (newline key lists) from $STORE_DIR.
# An absent file means "nothing installed yet" (every entry is missing); a file
# that exists but does not parse fails the config dir instead, so a corrupt
# store is never mistaken for an empty one and re-installed wholesale (#2344 F-2).
# A zero-byte file or a non-object counts as corrupt too: jq reads an empty file
# as no input and exits 0, which would otherwise look like an empty store.
_store_keys() {
	[ -s "$1" ] || return 1
	jq -r "$2"' | if type == "object" then keys[] else error("not an object") end' "$1" 2>/dev/null
}
_load_store() {
	local f
	STORE_MPS=""
	STORE_PLS=""
	f="$STORE_DIR/known_marketplaces.json"
	if [ -e "$f" ] && ! STORE_MPS=$(_store_keys "$f" '.'); then
		ux_error "플러그인 저장소 파일을 읽을 수 없음: $f — 복원하지 않음"
		return 1
	fi
	f="$STORE_DIR/installed_plugins.json"
	if [ -e "$f" ]; then
		if ! jq -se 'length == 1 and (.[0].plugins | type == "object" and all(.[]; type == "array" and all(.[]; type == "object")))' "$f" >/dev/null 2>&1; then
			ux_error "플러그인 저장소 파일을 읽을 수 없음: $f — 복원하지 않음"
			return 1
		fi
		STORE_PLS=$(jq -r '.plugins | to_entries[] | select(any(.value[]; .scope == "user")) | .key' "$f")
	fi
	# Accounts share one store: a real run installs once and only enables in the
	# next account, so the preview must see the previous account's additions.
	if [ "$DRY_RUN" -eq 1 ]; then
		f=$(cd -P "$STORE_DIR" 2>/dev/null && pwd) || f="$STORE_DIR"
		if [ "$f" != "$DRY_STORE" ]; then
			DRY_STORE="$f"
			DRY_MPS=""
			DRY_PLS=""
		fi
		STORE_MPS="${STORE_MPS}"$'\n'"${DRY_MPS}"
		STORE_PLS="${STORE_PLS}"$'\n'"${DRY_PLS}"
	fi
	return 0
}

# Load enabled state per account; malformed settings must not trigger mass writes.
# Only settings.json counts: Claude Code does not read settings.local.json in
# the account dir (#2630).
_load_enabled() {
	local f="$CLAUDE_CONFIG_DIR/settings.json"
	ENABLED_PLS=""
	[ -e "$f" ] || return 0
	if ! jq -se 'length == 1 and (.[0] | type == "object" and ((.enabledPlugins // {}) | type == "object"))' "$f" >/dev/null 2>&1; then
		ux_error "계정 설정 파일을 읽을 수 없음: $f"
		return 1
	fi
	ENABLED_PLS=$(jq -r '(.enabledPlugins // {}) | to_entries[] | select(.value == true) | .key' "$f")
}

# _check_tombstoned <kind> <store-list> <expected-list> <untombstoned-list> —
# INFO line per entry the tombstone dropped from <expected> that is not installed.
_check_tombstoned() {
	local name
	while IFS= read -r name; do
		[ -n "$name" ] || continue
		_in_list "$name" "$3" || _in_list "$name" "$2" ||
			printf 'INFO: %s not installed on purpose (removed.local.json): %s%s\n' "$1" "$name" "$ACCT_TAG"
	done <<<"$4"
}

_check_pass() {
	local name drift=0 expected_mps expected_pls public_mps public_pls private_mps private_pls
	expected_mps=$(printf '%s' "$PUB_MP_JSON" | jq -r 'keys[]' 2>/dev/null)
	expected_pls=$(printf '%s' "$PUB_PL_JSON" | jq -r '(.plugins // [])[]' 2>/dev/null)
	public_mps=$expected_mps
	public_pls=$expected_pls
	private_mps=$(printf '%s' "$PRIV_MP_JSON" | jq -r 'keys[]' 2>/dev/null)
	private_pls=$(printf '%s' "$PRIV_PL_JSON" | jq -r '(.plugins // [])[]' 2>/dev/null)
	if [ "$COMPANY_ACTIVE" -eq 1 ]; then
		expected_mps=$(printf '%s\n%s\n' "$expected_mps" "$(printf '%s' "$PRIV_MP_JSON" | jq -r 'keys[]' 2>/dev/null)" | sed '/^$/d' | sort -u)
		expected_pls=$(printf '%s\n%s\n' "$expected_pls" "$(printf '%s' "$PRIV_PL_JSON" | jq -r '(.plugins // [])[]' 2>/dev/null)" | sed '/^$/d' | sort -u)
	fi
	while IFS= read -r name; do
		[ -n "$name" ] || continue
		_in_list "$name" "$STORE_MPS" || {
			printf 'WARN: marketplace not installed: %s%s\n' "$name" "$ACCT_TAG"
			drift=1
		}
	done <<<"$expected_mps"
	while IFS= read -r name; do
		[ -n "$name" ] || continue
		if ! _in_list "$name" "$STORE_PLS"; then
			printf 'WARN: plugin not installed: %s%s\n' "$name" "$ACCT_TAG"
			drift=1
		elif ! _in_list "$name" "$ENABLED_PLS"; then
			printf 'WARN: plugin disabled: %s%s\n' "$name" "$ACCT_TAG"
			drift=1
		fi
	done <<<"$expected_pls"
	# 묘비(removed.local.json)로 뺀 계약 항목 = 이 PC 에서 의도적 미설치. drift 가
	# 아니므로 WARN 대신 INFO — 조용히 사라지지 않도록 이름은 보인다.
	_check_tombstoned marketplace "$STORE_MPS" "$public_mps" \
		"$(_merged_marketplaces "$SCRIPT_DIR/marketplaces.json" "$SCRIPT_DIR/marketplaces.local.json" "" | jq -r 'keys[]' 2>/dev/null)"
	_check_tombstoned plugin "$STORE_PLS" "$public_pls" \
		"$(_merged_plugins "$SCRIPT_DIR/plugins.json" "$SCRIPT_DIR/plugins.local.json" "" | jq -r '(.plugins // [])[]' 2>/dev/null)"
	if [ "$COMPANY_ACTIVE" -eq 1 ]; then
		_check_tombstoned marketplace "$STORE_MPS" "$private_mps" \
			"$(_merged_marketplaces "$PRIV/marketplaces.json" "$PRIV/marketplaces.local.json" "" | jq -r 'keys[]' 2>/dev/null)"
		_check_tombstoned plugin "$STORE_PLS" "$private_pls" \
			"$(_merged_plugins "$PRIV/plugins.json" "$PRIV/plugins.local.json" "" | jq -r '(.plugins // [])[]' 2>/dev/null)"
	fi
	[ "$drift" -eq 0 ] && ux_success "drift 없음"
	return "$drift"
}

# _install_plugin <id> — takes update-plugins.sh's lock: both scripts rewrite
# the shared installed_plugins.json, so a concurrent skills-sync must not race
# (#2344 F-7). shortcut: no lock where flock is missing (stock macOS), as there.
_install_plugin() {
	if command -v flock >/dev/null 2>&1; then
		flock "${TMPDIR:-/tmp}/dotfiles-update-plugins.$(id -u).lock" \
			claude plugin install "$1" </dev/null 2>&1
	else
		claude plugin install "$1" </dev/null 2>&1
	fi
}

# _claude_run <out-var> <cmd...> — run a claude call, echo its output as
# before, and keep it in <out-var> for _failure_kind (#2453).
_claude_run() {
	local _cr_var="$1" _cr_out _cr_rc
	shift
	_cr_out=$("$@" </dev/null 2>&1)
	_cr_rc=$?
	if [ -n "$_cr_out" ]; then printf '%s\n' "$_cr_out"; fi
	printf -v "$_cr_var" '%s' "$_cr_out"
	return "$_cr_rc"
}

# $1/$2 are merged manifest CONTENT (from _merged_*), not file paths — an
# empty string means "this scope has no manifest at all". Only entries absent
# from the store (_load_store) reach the CLI. Here-docs, not `jq | while`, so
# the counters survive the loops (a pipe runs them in a subshell).
_restore_from() {
	local mp_json="$1" pl_json="$2" label="$3" name repo plugin out fix failed_mps="" perm_mps=""
	if [ -z "$mp_json" ] || [ -z "$pl_json" ]; then
		ux_info "  (${label} manifest 없음 — 건너뜀)"
		return 0
	fi
	ux_section "${label} marketplaces"
	# `</dev/null` on the CLI calls: claude must not drain the here-doc.
	while IFS=$'\t' read -r name repo; do
		[ -n "$name" ] || continue
		if _in_list "$name" "$STORE_MPS"; then
			PRESENT=$((PRESENT + 1))
		elif [ "$DRY_RUN" -eq 1 ] || _add_marketplace out "$repo"; then
			ux_success "  add: ${name} (${repo})"
			MP_ADDED=$((MP_ADDED + 1))
			DRY_MPS="${DRY_MPS}${name}"$'\n'
		elif [ "$(_failure_kind "$out")" = permanent ]; then
			fix=$(_mp_fix "$label" "$name" "$repo")
			# skills-register refuses a name collision, so only removal fixes it.
			if [ "$label" = "사내 전용" ] && grep -Eqi 'conflict|collision' <<<"$out"; then
				fix="skills-register --remove $name"
			fi
			_fail_permanent "marketplace add ${name} (${repo})${ACCT_TAG}" "$name" "$fix"
			perm_mps="${perm_mps}${name}"$'\t'"${fix}"$'\n'
			failed_mps="${failed_mps}${name}"$'\n'
		else
			_fail_transient "marketplace add ${name} (${repo})${ACCT_TAG} — 계속 진행" "$name"
			failed_mps="${failed_mps}${name}"$'\n'
		fi
	done <<EOF
$(printf '%s' "$mp_json" | jq -r 'to_entries[] | "\(.key)\t\(.value)"')
EOF
	ux_section "${label} plugins"
	while read -r plugin; do
		[ -n "$plugin" ] || continue
		if _in_list "$plugin" "$STORE_PLS"; then
			PRESENT=$((PRESENT + 1))
			if ! _in_list "$plugin" "$ENABLED_PLS"; then
				if [ "$DRY_RUN" -eq 1 ] || _claude_run out claude plugin enable "$plugin" --scope user; then
					ux_success "  enable: ${plugin}${ACCT_TAG}"
					PL_ENABLED=$((PL_ENABLED + 1))
					ENABLED_PLS="${ENABLED_PLS}"$'\n'"${plugin}"
				else
					_fail_transient "enable ${plugin}${ACCT_TAG} — 계속 진행" "$plugin"
				fi
			fi
		elif _in_list "${plugin##*@}" "$failed_mps"; then
			# Its marketplace was not added, so the install could only fail too.
			fix=$(awk -F'\t' -v n="${plugin##*@}" '$1 == n { print $2; exit }' <<<"$perm_mps")
			if [ -n "$fix" ]; then
				_fail_permanent "install ${plugin}${ACCT_TAG} (마켓플레이스 추가 실패)" "$plugin" "$fix"
			else
				_fail_transient "install ${plugin}${ACCT_TAG} (마켓플레이스 추가 실패)" "$plugin"
			fi
		elif [ "$DRY_RUN" -eq 1 ] || _claude_run out _install_plugin "$plugin"; then
			ux_success "  install: ${plugin}${ACCT_TAG}"
			PL_INSTALLED=$((PL_INSTALLED + 1))
			DRY_PLS="${DRY_PLS}${plugin}"$'\n'
		elif [ "$(_failure_kind "$out")" = permanent ]; then
			repo=$(printf '%s' "$mp_json" | jq -r --arg k "${plugin##*@}" '.[$k] // empty')
			if [ "$label" != "사내 전용" ]; then
				fix="claude/plugin/plugins.json(.local.json) 의 ${plugin} 수정 — upstream PR"
			elif grep -Eqi 'conflict|collision' <<<"$out"; then
				# A name collision is refused by skills-register too, so re-registering
				# would loop; dropping the duplicate marketplace is the fix.
				fix="skills-register --remove ${plugin##*@}"
			elif [ -n "$repo" ] && grep -Eqi 'plugin.*not found|not found in marketplace' <<<"$out"; then
				# Re-registering keeps the plugin selection (#2455) and --remove would
				# drop the whole marketplace, so the one gone entry is dropped by hand.
				fix="claude/plugin/company/plugins.json 에서 ${plugin} 삭제 후 publish-sync.sh (plugins.local.json 항목이면 그 파일에서 삭제, 게시 불필요)"
			elif [ -n "$repo" ]; then
				# Any other permanent error (schema, ...) is fixed in the repo, not by
				# dropping a valid plugin from the shared manifest.
				fix="$repo 의 .claude-plugin/marketplace.json 확인·수정 후 skills-sync --restore"
			else
				fix="skills-register --remove ${plugin##*@}"
			fi
			_fail_permanent "install ${plugin}${ACCT_TAG}" "$plugin" "$fix"
		else
			_fail_transient "install ${plugin}${ACCT_TAG} — 계속 진행" "$plugin"
		fi
	done <<EOF
$(printf '%s' "$pl_json" | jq -r '(.plugins // [])[]')
EOF
}

# --- --sync prune pass helpers --------------------------------------------
# Keep-sets: names/ids that must NOT be pruned. Union of every in-scope SSOT
# manifest plus the local whitelist. Using the union (not per-manifest
# ownership) is what stops the public pass from mistaking a company-only entry
# for surplus — the design's chosen resolution.
#
# Read the keep-set off the SAME merged manifests the restore pass installs
# from (#1685). Enumerating the files a second time here is what would let the
# two lists drift, and a keep-set that lags the restore-set makes --sync prune
# exactly what the add pass just installed — a self-oscillating sync.
_keep_marketplaces() {
	printf '%s' "$PUB_MP_JSON" | jq -r 'keys[]' 2>/dev/null
	[ "$COMPANY_ACTIVE" -eq 1 ] && printf '%s' "$PRIV_MP_JSON" | jq -r 'keys[]' 2>/dev/null
	[ -f "$WHITELIST" ] && jq -r '(.marketplaces // [])[]' "$WHITELIST" 2>/dev/null
	return 0
}
_keep_plugins() {
	printf '%s' "$PUB_PL_JSON" | jq -r '(.plugins // [])[]' 2>/dev/null
	[ "$COMPANY_ACTIVE" -eq 1 ] && printf '%s' "$PRIV_PL_JSON" | jq -r '(.plugins // [])[]' 2>/dev/null
	[ -f "$WHITELIST" ] && jq -r '(.plugins // [])[]' "$WHITELIST" 2>/dev/null
	return 0
}

# Local marketplaces eligible for pruning: every known marketplace EXCEPT
# source:directory ones (machine-local, non-reproducible — a Non-Goal to track,
# so never a prune candidate either).
_local_marketplaces() {
	[ -f "$MP_LOCAL" ] || return 0
	jq -r 'to_entries[] | select(.value.source.source != "directory") | .key' \
		"$MP_LOCAL" 2>/dev/null
	return 0
}
# Local prune-eligible plugins: scope:user only, excluding any whose marketplace
# is directory-sourced. Mirrors exactly what the hook records into the manifest,
# so the two never disagree on what's in scope.
_local_plugins() {
	[ -f "$PL_LOCAL" ] || return 0
	local mp_src
	mp_src=$(_claude_plugin_read_json_or "$MP_LOCAL" '{}')
	jq -r --argjson m "$mp_src" '
        (.plugins // {}) | to_entries[]
        | select(any(.value[]?; .scope == "user"))
        | .key
        | select(($m[(. | split("@") | last)] | .source?.source? // "") != "directory")
    ' "$PL_LOCAL" 2>/dev/null
	return 0
}

# _prune_pass — the --sync surplus removal, scoped to the current
# CLAUDE_CONFIG_DIR. Local ground truth defaults to the TARGET account's own
# plugins/ dir (so a per-account restore prunes against that account's real
# state), overridable via CLAUDE_SHARED_PLUGINS_DIR (tests point this at a
# fixture). SHARED_DIR/MP_LOCAL/PL_LOCAL/WHITELIST are intentionally global so
# the _keep_*/_local_* helpers above resolve them.
_prune_pass() {
	SHARED_DIR="${CLAUDE_SHARED_PLUGINS_DIR:-$CLAUDE_CONFIG_DIR/plugins}"
	MP_LOCAL="$SHARED_DIR/known_marketplaces.json"
	PL_LOCAL="$SHARED_DIR/installed_plugins.json"
	WHITELIST="$SCRIPT_DIR/.local-marketplaces.json"

	ux_section "sync: 잉여 항목 정리 (SSOT 에 없는 로컬 항목)"
	local surplus_pl surplus_mp
	surplus_pl=$(comm -23 <(_local_plugins | sort -u) <(_keep_plugins | sort -u))
	surplus_mp=$(comm -23 <(_local_marketplaces | sort -u) <(_keep_marketplaces | sort -u))

	if [ -z "$surplus_pl" ] && [ -z "$surplus_mp" ]; then
		ux_info "  (제거할 잉여 항목 없음 — SSOT 와 로컬이 일치)"
	fi

	# Uninstall plugins BEFORE removing their marketplaces so a plugin is never
	# orphaned by its marketplace disappearing first.
	printf '%s\n' "$surplus_pl" |
		while read -r plugin; do
			[ -n "$plugin" ] || continue
			ux_warning "  uninstall: ${plugin}"
			if [ "$DRY_RUN" -eq 0 ]; then
				claude plugin uninstall "$plugin" </dev/null || ux_error "    실패 — 계속 진행"
			fi
		done
	printf '%s\n' "$surplus_mp" |
		while read -r name; do
			[ -n "$name" ] || continue
			ux_warning "  remove: ${name}"
			if [ "$DRY_RUN" -eq 0 ]; then
				claude plugin marketplace remove "$name" </dev/null || ux_error "    실패 — 계속 진행"
			fi
		done
}

# _run_for_config_dir — one full restore against the exported CLAUDE_CONFIG_DIR.
_run_for_config_dir() {
	ux_section "대상 config dir: ${CLAUDE_CONFIG_DIR}"
	STORE_DIR="${CLAUDE_SHARED_PLUGINS_DIR:-$CLAUDE_CONFIG_DIR/plugins}"
	# No store path yet = claude/setup.sh has not linked this account to the
	# shared store. Calling claude now would create a real plugins/ dir that
	# the link then collides with (update-plugins.sh policy, #2344 F-11).
	# skills-sync (--skip-without-claude) skips; a direct run fails instead, so a
	# bootstrap run before setup is never mistaken for a successful restore.
	if [ "$DRY_RUN" -eq 0 ] && [ ! -e "$STORE_DIR" ]; then
		if [ "$SKIP_NO_CLAUDE" -eq 1 ]; then
			if [ "$CHECK" -eq 1 ]; then
				# Drift, not a pass: skills-sync lists only WARN: lines (#2514).
				printf 'WARN: 플러그인 저장소 없음: %s — 먼저 ./claude/setup.sh 실행. 건너뜀.\n' "$STORE_DIR"
				CHECK_RC=1
			else
				ux_warning "  플러그인 저장소 없음: $STORE_DIR — 먼저 ./claude/setup.sh 실행. 건너뜀."
			fi
		else
			ux_error "  플러그인 저장소 없음: $STORE_DIR — 먼저 ./claude/setup.sh 를 실행하세요."
			_count_transient "$STORE_DIR"
		fi
		return 0
	fi
	if ! _load_store || ! _load_enabled; then
		_count_transient "$CLAUDE_CONFIG_DIR"
		return 0
	fi
	if [ "$CHECK" -eq 1 ]; then
		_check_pass || CHECK_RC=1
		return 0
	fi

	_restore_from "$PUB_MP_JSON" "$PUB_PL_JSON" "공용"

	if [ "$MODE" = "internal" ]; then
		if [ "$COMPANY_ACTIVE" -eq 1 ]; then
			_restore_from "$PRIV_MP_JSON" "$PRIV_PL_JSON" "사내 전용"
		else
			ux_info "(사내 전용 레포 미설정 — 먼저 실행: git clone <GHES private repo url> $PRIV)"
		fi
	else
		ux_info "(모드: ${MODE:-미설정} — 사내 전용 manifest는 internal에서만 복원)"
	fi

	if [ "$SYNC" -eq 1 ]; then
		_prune_pass
	fi
}

# --- driver: restore into each account-routed config dir ------------------
_cfgs=$(_target_config_dirs)
while IFS= read -r _cfg; do
	[ -n "$_cfg" ] || continue
	case "$_cfgs" in *$'\n'*) ACCT_TAG=" (${_cfg##*/.claude-})" ;; esac
	export CLAUDE_CONFIG_DIR="$_cfg"
	_run_for_config_dir
done <<<"$_cfgs"

ux_section "Summary"
if [ "$DRY_RUN" -eq 1 ]; then
	ux_bullet "Marketplaces (would add): $MP_ADDED"
	ux_bullet "Plugins (would install): $PL_INSTALLED"
	ux_bullet "Enabled (would enable): $PL_ENABLED"
else
	ux_bullet "Marketplaces added: $MP_ADDED"
	ux_bullet "Plugins installed: $PL_INSTALLED"
	ux_bullet "Enabled: $PL_ENABLED"
fi
ux_bullet "Already present: $PRESENT"
ux_bullet "Failed: $FAILED"
if [ "$PERM_FAILED" -gt 0 ]; then
	ux_error "재실행으로 해결되지 않는 영구 실패 ${PERM_FAILED}건 — 아래 조치 후 다시 실행하세요:"
	while IFS= read -r fix; do
		[ -n "$fix" ] && ux_error "  조치: $fix"
	done <<<"$PERM_FIXES"
fi
if [ "$FAILED" -gt "$PERM_FAILED" ]; then
	ux_error "복원 실패 $((FAILED - PERM_FAILED))건 — 네트워크/인증 확인 후 다시 실행하면 남은 항목만 재시도합니다."
fi
if [ "$FAILED" -gt 0 ]; then
	[ "$CHECK" -eq 1 ] && exit 3
	exit 1
fi
if [ "$CHECK" -eq 1 ]; then exit "$CHECK_RC"; fi
if [ "$DRY_RUN" -eq 0 ] && [ $((MP_ADDED + PL_INSTALLED + PL_ENABLED)) -gt 0 ]; then
	ux_success "완료. 새 Claude Code 세션을 시작해 스킬이 로드됐는지 확인하세요."
else
	ux_success "완료."
fi
