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
