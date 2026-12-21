#!/bin/sh
# shellcheck shell=bash
# shell-common/tools/custom/lib/claude_accounts_default.sh
# claude-accounts default [<acct>] (#2576): show or persist the default account.
# The store is the CLAUDE_DEFAULT_ACCOUNT= line of env/claude.local.sh; reading
# and writing it lives in lib/claude_default_account.sh (single parser/writer).
#
# Source-only, no interactive guard. Function definitions only.

_cad_sc="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}"
command -v _claude_default_account_write >/dev/null 2>&1 ||
    . "$_cad_sc/lib/claude_default_account.sh"
unset _cad_sc

claude_accounts_default() {
    case "${1:-}" in
    '')
        _cad_stored=$(_claude_default_account_stored) || _cad_stored=""
        if [ -n "$_cad_stored" ]; then
            ux_info "default: $_cad_stored (stored in claude.local.sh)"
        else
            ux_info "default: $(_claude_default_account) (no stored value; setup-mode default)"
        fi
        unset _cad_stored
        ;;
    -*)
        ux_error "Unknown option: $1"
        return 1
        ;;
    *)
        if ! _claude_resolve_account --list | grep -qx -- "$1"; then
            ux_error "Not an enabled account: $1 (enabled: $(_claude_resolve_account --list | tr '\n' ' '))"
            return 1
        fi
        _claude_default_account_write "$1" || { ux_error "Could not write claude.local.sh"; return 1; }
        ux_success "default account -> $1 (cron jobs and new shells follow; current shell: export CLAUDE_DEFAULT_ACCOUNT=$1)"
        ;;
    esac
}
