#!/bin/sh
# shellcheck shell=bash
# shell-common/tools/custom/lib/claude_accounts_default.sh
# claude-accounts default [<acct>] (#2576, #2579): show or persist the default
# account. The store is the CLAUDE_DEFAULT_ACCOUNT= line of env/claude.local.sh;
# reading and writing it lives in lib/claude_default_account.sh (single
# parser/writer).
#
# Source-only, no interactive guard. Function definitions only.

_cad_sc="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}"
command -v _claude_default_account_write >/dev/null 2>&1 ||
    . "$_cad_sc/lib/claude_default_account.sh"
command -v _dotfiles_setup_mode_accounts >/dev/null 2>&1 ||
    . "$_cad_sc/util/setup_mode_read.sh"
unset _cad_sc

# `default --help` text (the main `claude-accounts --help` repeats the examples).
_claude_accounts_default_usage() {
    ux_info "Usage: claude-accounts default [<account>]"
    ux_info "  (no arg)    Show the default account, where it comes from, and the enabled accounts"
    ux_info "  <account>   Store it in claude.local.sh (cron jobs and new shells follow)"
    ux_info ""
    ux_info "Examples:"
    ux_info "  claude-accounts default            # show current default + enabled accounts"
    ux_info "  claude-accounts default work1      # monthly switch: claude-yolo and cron now use work1"
    ux_info "  claude-accounts default --help"
}

# Warn when the calling shell exports a value the store no longer holds.
_claude_accounts_default_stale_warn() {
    if [ -n "${CLAUDE_DEFAULT_ACCOUNT:-}" ] && [ "$CLAUDE_DEFAULT_ACCOUNT" != "$_cad_cur" ]; then
        ux_warning "This shell still has CLAUDE_DEFAULT_ACCOUNT=$CLAUDE_DEFAULT_ACCOUNT (start a new shell: exec \$SHELL)"
    fi
}

claude_accounts_default() {
    _claude_accounts_default_run "$@"
    set -- $?
    unset _cad_single _cad_cur _cad_a _cad_dir
    return "$1"
}

_claude_accounts_default_run() {
    if [ "$#" -gt 1 ]; then
        ux_error "Too many arguments: $*"
        _claude_accounts_default_usage
        return 1
    fi
    case "${1:-}" in
    -h | --help | help)
        _claude_accounts_default_usage
        return 0
        ;;
    esac
    _cad_single=""
    [ "$(_dotfiles_setup_mode_accounts)" = single ] &&
        _cad_single="Single-account PC: ~/.claude only; claude-yolo and cron ignore CLAUDE_DEFAULT_ACCOUNT"
    # Effective value without the caller's env: stored, else the mode default.
    _cad_cur=$(CLAUDE_DEFAULT_ACCOUNT='' _claude_default_account)
    case "${1:-}" in
    '')
        if _claude_default_account_stored >/dev/null; then
            ux_info "default: $_cad_cur (stored in claude.local.sh)"
        else
            ux_info "default: $_cad_cur (no stored value; setup-mode default)"
        fi
        ux_info "Enabled accounts:"
        for _cad_a in $(_claude_resolve_account --list); do
            if [ "$_cad_a" = "$_cad_cur" ]; then
                ux_info "  * $_cad_a"
            else
                ux_info "    $_cad_a"
            fi
        done
        [ -n "$_cad_single" ] || _claude_accounts_default_stale_warn
        [ -z "$_cad_single" ] || ux_info "$_cad_single"
        ;;
    -*)
        ux_error "Unknown option: $1"
        _claude_accounts_default_usage
        return 1
        ;;
    *)
        if [ -n "$_cad_single" ]; then
            ux_error "$_cad_single"
            return 1
        fi
        if ! _cad_dir=$(_claude_resolve_account "$1"); then
            ux_error "Not an enabled account: $1 (enabled: $(_claude_resolve_account --list | tr '\n' ' '))"
            return 1
        fi
        if [ ! -d "$_cad_dir" ]; then
            ux_error "Config dir missing: $_cad_dir"
            ux_info "Create it first: claude-accounts setup"
            return 1
        fi
        # Only a stored value counts: pinning the mode default is still a
        # write, so it silences aicron's "nothing stored" warning.
        if [ "$1" = "$_cad_cur" ] && _claude_default_account_stored >/dev/null; then
            ux_info "Default account is already $1 — nothing to change."
            _claude_accounts_default_stale_warn
            return 0
        fi
        _claude_default_account_write "$1" || { ux_error "Could not write claude.local.sh"; return 1; }
        ux_success "default account -> $1 (cron jobs and new shells follow; current shell: export CLAUDE_DEFAULT_ACCOUNT=$1)"
        ;;
    esac
}

# claude-accounts login <account> [<email>] (#2615): sign that account in again
# and, only when the resulting login is that email, store it as the expected
# CLAUDE_ACCOUNT_EMAIL_<account>.
claude_accounts_login() {
    case "${1:-}" in
    -h | --help | help)
        _claude_accounts_help
        return 0
        ;;
    esac
    if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
        ux_error "Usage: claude-accounts login <account> [<email>]"
        return 1
    fi
    if [ "$(_dotfiles_setup_mode_accounts)" = single ]; then
        ux_error "Single-account PC: claude-accounts login is not used (run: claude auth login)"
        return 1
    fi
    if ! _cal_dir=$(_claude_resolve_account "$1"); then
        ux_error "Not an enabled account: $1 (enabled: $(_claude_resolve_account --list | tr '\n' ' '))"
        return 1
    fi
    if [ ! -d "$_cal_dir" ]; then
        ux_error "Config dir missing: $_cal_dir (run: claude-accounts setup)"
        return 1
    fi
    _cal_store="${CLAUDE_ACCOUNTS_LOCAL_FILE:-${SHELL_COMMON}/env/claude.local.sh}"
    _cal_var="CLAUDE_ACCOUNT_EMAIL_$1"
    # '-' is legal in an account name but not in a variable name.
    case "$1" in *-*) _cal_var="" ;; esac
    _cal_email="${2:-}"
    if [ -z "$_cal_email" ] && [ -n "$_cal_var" ]; then
        # the store first: this shell's exported value goes stale after a login
        _cal_email=$(sed -n "s/^[[:space:]]*\(export[[:space:]]*\)\{0,1\}${_cal_var}=[\"']\{0,1\}\([^\"'#[:space:]]*\).*/\2/p" "$_cal_store" 2>/dev/null | tail -n 1)
        # "$VAR" is not evaluated by sed: take the shell's expanded value
        case "$_cal_email" in '' | *'$'* | *'`'*) _cal_email=$(_claude_expected_email "$1") ;; esac
    fi
    # the email lands in a sourced shell file: allow-list, never quote-escape
    case "$_cal_email" in
    '' | -* | *[!A-Za-z0-9._+@-]* | *@*@*) _cal_ok=0 ;;
    ?*@?*.?*) _cal_ok=1 ;;
    *) _cal_ok=0 ;;
    esac
    if [ "$_cal_ok" != 1 ]; then
        ux_error "Invalid or missing email: '${_cal_email}'"
        ux_info "Usage: claude-accounts login <account> <email>"
        return 1
    fi

    if ! command -v jq >/dev/null 2>&1; then
        ux_error "jq is required to verify the signed-in email"
        return 1
    fi

    ux_info "Signing in '$1' as $_cal_email ($_cal_dir)"
    ux_info "If the browser still holds another Google session, use a private window."
    if ! CLAUDE_CONFIG_DIR="$_cal_dir" claude auth login --email "$_cal_email"; then
        ux_error "Login failed; expected email not changed"
        return 1
    fi
    _cal_actual=$(jq -r '.oauthAccount?.emailAddress? // empty' "$_cal_dir/.claude.json" 2>/dev/null)
    if [ "$(printf '%s' "$_cal_actual" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "$_cal_email" | tr '[:upper:]' '[:lower:]')" ]; then
        ux_warning "'$1' is now signed in as '${_cal_actual:-unknown}', not $_cal_email; expected email not changed"
        ux_info "Sign out of that Google account in the browser, then run this again."
        return 1
    fi
    for _cal_other in $(_claude_resolve_account --list); do
        [ "$_cal_other" != "$1" ] || continue
        _cal_json="$(_claude_resolve_account "$_cal_other")/.claude.json"
        if [ "$(jq -r '.oauthAccount?.emailAddress? // empty' "$_cal_json" 2>/dev/null)" = "$_cal_actual" ]; then
            ux_warning "'$_cal_other' uses $_cal_actual too: both share one subscription limit"
        fi
    done
    if [ -z "$_cal_var" ]; then
        ux_warning "'$1' contains '-', so no expected email is stored"
    else
        # the server's casing: status and claude-yolo compare exactly
        _claude_local_export_write "$_cal_var" "$_cal_actual" "$_cal_store" ||
            { ux_error "Could not write $_cal_store"; return 1; }
    fi
    ux_success "'$1' signed in as $_cal_actual (apply to this shell: exec \$SHELL)"
}
