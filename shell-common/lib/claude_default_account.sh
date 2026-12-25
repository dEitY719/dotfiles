#!/bin/sh
# shell-common/lib/claude_default_account.sh
# The one resolver for "which Claude account is the default here" (#2576).
#
# Guard-free pure lib: functions only, no output at file scope, POSIX sh.
# Cron jobs (aicron_run.sh), the herdr pane router (herdr_pane.sh) and any
# writer of claude.local.sh read the default through this file, so switching
# accounts is one edit of claude.local.sh — never a second copy of the rule.
#
# Priority (first non-empty wins):
#   a) CLAUDE_DEFAULT_ACCOUNT in the caller's environment — a one-off
#      override; avatar-issue-watcher --account takes this path and is
#      therefore never persisted.
#   b) the last active `[export] CLAUDE_DEFAULT_ACCOUNT=<name>` line of
#      shell-common/env/claude.local.sh (CLAUDE_ACCOUNTS_LOCAL_FILE overrides
#      the path). The file is parsed, never sourced: cron must not run
#      arbitrary code from it.
#   c) the setup-mode default: single-account mode (internal) -> work,
#      otherwise -> personal. Same table as env/claude.sh.
#
# DOTFILES_SKIP_LOCAL_ENV (test isolation, #2031) skips (b) unless
# CLAUDE_ACCOUNTS_LOCAL_FILE names a file explicitly.

# The account the store file names, parsed not sourced. $1 = file.
# Prints the value of the last active assignment; returns 1 when the file is
# unreadable or has none. Comment lines, and assignments whose value is not a
# plain account name (e.g. "${VAR:-x}"), are ignored.
# shortcut: shell structure is not evaluated — an assignment inside an
# if/case branch still counts as a line, so interactive shells (which source
# the file) can disagree with cron. Keep the store a single literal line.
_claude_accounts_default_file_value() {
    [ -r "${1:-}" ] || return 1
    _cdafv=$(sed -n "s/^[[:space:]]*\(export[[:space:]][[:space:]]*\)\{0,1\}CLAUDE_DEFAULT_ACCOUNT=[\"']\{0,1\}\([A-Za-z0-9._-][A-Za-z0-9._-]*\)[\"']\{0,1\}[[:space:]]*\(#.*\)\{0,1\}$/\2/p" "$1" | tail -n 1)
    if [ -z "${_cdafv}" ]; then
        unset _cdafv
        return 1
    fi
    printf '%s\n' "${_cdafv}"
    unset _cdafv
}

# Persist the default: $1 = account name, $2 = store file (optional; default
# CLAUDE_ACCOUNTS_LOCAL_FILE or <shell-common>/env/claude.local.sh). Drops every
# active assignment, then appends one literal `export` line so the parser's
# "single literal line" assumption holds. Comments and other lines are kept.
# The name is not checked against CLAUDE_ENABLED_ACCOUNTS: the caller does that.
# A symlinked store is resolved first and the new content is renamed onto
# its target from a temp file in the same directory: atomic for concurrent
# readers (aicron, new shells), and the symlink and file mode survive (#2579).
_claude_default_account_write() {
    case "${1:-}" in
    '' | *[!A-Za-z0-9._-]*) return 2 ;;
    esac
    _claude_local_export_write CLAUDE_DEFAULT_ACCOUNT "$1" "${2:-}"
}

# Raw value of the last active assignment: $1 = name, $2 = store file.
# Parsed, not evaluated: "$VAR" comes back literally.
_claude_local_export_read() {
    sed -n "s/^[[:space:]]*\(export[[:space:]]*\)\{0,1\}${1}=[\"']\{0,1\}\([^\"'#[:space:]]*\).*/\2/p" "$2" 2>/dev/null | tail -n 1
}

# Same store, any variable: $1 = name, $2 = value, $3 = store file (optional).
# Writes the value unquoted, so the caller must have validated both.
_claude_local_export_write() {
    _cdaw_var="$1"
    _cdaw_val="$2"
    _cdaw_f="${3:-${CLAUDE_ACCOUNTS_LOCAL_FILE:-${SHELL_COMMON:-${DOTFILES_ROOT:-${HOME:-}/dotfiles}/shell-common}/env/claude.local.sh}}"
    # shortcut: readlink -f is not POSIX (GNU, BSD/macOS 12.3+); without it a
    # symlinked store is replaced by a regular file. Upgrade if older hosts matter.
    _cdaw_real=$(readlink -f -- "${_cdaw_f}" 2>/dev/null) && [ -n "${_cdaw_real}" ] &&
        _cdaw_f="${_cdaw_real}"
    _cdaw_tmp=$(mktemp "${_cdaw_f}.XXXXXX") || return 1
    _cdaw_rc=0
    if [ -f "${_cdaw_f}" ]; then
        # cp -p hands the temp file the store's mode; `>` below keeps it.
        cp -p "${_cdaw_f}" "${_cdaw_tmp}" || _cdaw_rc=1
        # grep -v exits 1 when every line was dropped; 2 is a real read error.
        grep -vE "^[[:space:]]*(export[[:space:]]+)?${_cdaw_var}=" "${_cdaw_f}" >"${_cdaw_tmp}"
        [ "$?" -le 1 ] || _cdaw_rc=1
    fi
    if [ "${_cdaw_rc}" -eq 0 ] &&
        printf 'export %s=%s\n' "${_cdaw_var}" "${_cdaw_val}" >>"${_cdaw_tmp}" &&
        # dropping the only line of an if/case block would break a sourced file
        { ! bash -n "${_cdaw_f}" 2>/dev/null || bash -n "${_cdaw_tmp}"; } &&
        mv -f "${_cdaw_tmp}" "${_cdaw_f}"; then
        :
    else
        _cdaw_rc=1
        rm -f "${_cdaw_tmp}"
    fi
    set -- "${_cdaw_rc}"
    unset _cdaw_var _cdaw_val _cdaw_f _cdaw_real _cdaw_tmp _cdaw_rc
    return "$1"
}

# Priority (b) alone: the stored value, or return 1 when there is none.
# $1 = shell-common dir (optional). Lets a caller tell "stored" from
# "fell through to the mode default" (aicron warns on the latter).
_claude_default_account_stored() {
    if [ -n "${CLAUDE_ACCOUNTS_LOCAL_FILE:-}" ] || [ -z "${DOTFILES_SKIP_LOCAL_ENV-}" ]; then
        _claude_accounts_default_file_value "${CLAUDE_ACCOUNTS_LOCAL_FILE:-${1:-${SHELL_COMMON:-${DOTFILES_ROOT:-${HOME:-}/dotfiles}/shell-common}}/env/claude.local.sh}"
        return
    fi
    return 1
}

# Resolve the default account (priority a > b > c above).
# $1 = shell-common dir (optional; default $SHELL_COMMON). Prints one name.
_claude_default_account() {
    if [ -n "${CLAUDE_DEFAULT_ACCOUNT:-}" ]; then
        printf '%s\n' "${CLAUDE_DEFAULT_ACCOUNT}"
        return 0
    fi
    _claude_default_account_stored "${1:-}" && return 0
    _cda_sc="${1:-${SHELL_COMMON:-${DOTFILES_ROOT:-${HOME:-}/dotfiles}/shell-common}}"
    _cda_mode=multi
    if ! command -v _dotfiles_setup_mode_accounts >/dev/null 2>&1 &&
        [ -r "${_cda_sc}/util/setup_mode_read.sh" ]; then
        # shellcheck source=/dev/null
        . "${_cda_sc}/util/setup_mode_read.sh"
    fi
    if command -v _dotfiles_setup_mode_accounts >/dev/null 2>&1; then
        _cda_mode=$(_dotfiles_setup_mode_accounts)
    fi
    case "${_cda_mode}" in
    single) printf 'work\n' ;;
    *) printf 'personal\n' ;;
    esac
    unset _cda_sc _cda_mode
}
