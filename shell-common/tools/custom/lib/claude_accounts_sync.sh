#!/bin/sh
# shellcheck shell=bash
# shell-common/tools/custom/lib/claude_accounts_sync.sh
# claude-accounts sync / unsync (issue #2525): external installers (GSD,
# graphify, ...) run without CLAUDE_CONFIG_DIR land only in ~/.claude. sync
# fans ~/.claude/skills/* (SKILL.md), ~/.claude/agents/*.md and the hooks of
# ~/.claude/settings.json that the SSOT claude/settings.json lacks out into
# every enabled account; unsync takes back exactly that.
#
# Source-only, no interactive guard. Function definitions only.
#
# Needs: ux_lib, util/setup_mode_read.sh, lib/skill_sources.sh and the
# account libs (_claude_resolve_account, _claude_link_one, _claude_ws_roots),
# sourced below when missing. The hook JSON merge is past the shell threshold
# and lives in tools/py/dotfiles_tools/claude_accounts/hooks.py.

_casy_sc="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}"
command -v _dotfiles_setup_mode_accounts >/dev/null 2>&1 ||
    . "$_casy_sc/util/setup_mode_read.sh"
# _claude_ws_roots has no lazy stub in tools/integrations/claude.sh.
if ! command -v _claude_ws_roots >/dev/null 2>&1; then
    # shellcheck source=claude_accounts_lifecycle.sh
    . "$_casy_sc/tools/custom/lib/claude_accounts_lifecycle.sh"
    # shellcheck source=claude_accounts_skills.sh
    . "$_casy_sc/tools/custom/lib/claude_accounts_skills.sh"
fi
unset _casy_sc

# _claude_sync_py <plan|merge|remove> <dst settings.local.json> — prints the
# hook count; empty stdout means it could not answer (shell-vs-python.md).
_claude_sync_py() {
    (cd "${SHELL_COMMON:?}/../tools/py" &&
        python3 -E -s -m dotfiles_tools.claude_accounts.hooks "$1" \
            "$HOME/.claude/settings.json" "$SHELL_COMMON/../claude/settings.json" "$2")
}

# _claude_sync_plugin_names <skills|agents> <account dir> — space-padded names
# installed plugins provide (" a b "); " " when unknown (then nothing is filtered).
_claude_sync_plugin_names() {
    printf ' %s ' "$(cd "${SHELL_COMMON:?}/../tools/py" &&
        python3 -E -s -m dotfiles_tools.claude_accounts.plugins "$1" "$2/plugins" 2>/dev/null | tr '\n' ' ')"
}

# _cws_root / _cws_rroot come from _claude_ws_roots (claude_accounts_skills.sh).
# shellcheck disable=SC2154

# _claude_sync_kind <plan|apply|list> <skills|agents> <account kind dir> <verbose>
# Counts into _cs_linked / _cs_skipped / _cs_conflict / _cs_pdup; _cs_fail=1 on a
# failed link. Names in _cs_dupes (plugin-provided) are skipped: linking them
# would add an un-namespaced duplicate of the plugin skill/agent.
_claude_sync_kind() {
    _csk_entries="$(find "$HOME/.claude/$2" -mindepth 1 -maxdepth 1 2>/dev/null | sort)"
    while IFS= read -r _csk_e; do
        [ -n "$_csk_e" ] || continue
        _csk_n="${_csk_e##*/}"
        case "$2" in
            skills) [ -f "$_csk_e/SKILL.md" ] || continue ;;
            *)
                # Agent definitions open with YAML frontmatter; skip stray docs
                # (README.md, AGENTS.md) that share the directory.
                case "$_csk_n" in *.md) ;; *) continue ;; esac
                [ -f "$_csk_e" ] || continue
                _csk_first=""
                IFS= read -r _csk_first <"$_csk_e" || :
                [ "$_csk_first" = "---" ] || continue
                ;;
        esac
        # Final target: a symlinked source entry is linked where it resolves.
        _csk_real=$(readlink -f "$_csk_e")
        # Workspace skills are plugin-loaded; setup prunes their flat links.
        [ "$2" = skills ] && [ -n "$_cws_root" ] &&
            _skill_under_workspace "$_csk_real" "$_cws_root" "$_cws_rroot" && continue
        case "$_cs_dupes" in
            *" $_csk_n "*)
                _cs_pdup=$((_cs_pdup + 1))
                if [ "$1" = list ]; then
                    ux_info "  PLUGIN-DUP $2/$_csk_n"
                elif [ "$4" = 1 ]; then
                    ux_info "  plugin-dup (skipped): $2/$_csk_n"
                fi
                continue
                ;;
        esac
        _csk_link="$3/$_csk_n"
        if [ -L "$_csk_link" ] && [ "$(readlink -f "$_csk_link" 2>/dev/null)" = "$_csk_real" ]; then
            _cs_skipped=$((_cs_skipped + 1))
            if [ "$1" = list ]; then
                ux_info "  OK $2/$_csk_n"
            elif [ "$4" = 1 ]; then
                ux_info "  ok: $_csk_link"
            fi
        elif [ -L "$_csk_link" ] || [ -e "$_csk_link" ]; then
            _cs_conflict=$((_cs_conflict + 1))
            if [ "$1" = list ]; then
                if [ -e "$_csk_link" ]; then
                    ux_warning "  FOREIGN $2/$_csk_n"
                else
                    ux_warning "  BROKEN $2/$_csk_n -> $(readlink "$_csk_link")"
                fi
            elif [ -L "$_csk_link" ]; then
                ux_warning "  keep (symlink to $(readlink "$_csk_link")): $_csk_link"
            else
                ux_warning "  keep (real file/dir, never replaced): $_csk_link"
            fi
        elif [ "$1" = list ]; then
            ux_warning "  MISSING $2/$_csk_n"
        elif [ "$1" = plan ]; then
            _cs_linked=$((_cs_linked + 1))
            [ "$4" = 1 ] && ux_info "  would link: $_csk_link -> $_csk_real"
        elif mkdir -p "$3" && _claude_sync_link "$_csk_real" "$_csk_n" "$3" "$4"; then
            _cs_linked=$((_cs_linked + 1))
        else
            ux_error "  link failed: $_csk_link -> $_csk_real"
            _cs_fail=1
        fi
    done <<CSK_ENTRIES
$_csk_entries
CSK_ENTRIES
    return 0
}

# _claude_sync_link <real> <name> <dir> <verbose> — _claude_link_one into one
# dir; its per-link lines only with -v.
_claude_sync_link() {
    if [ "$4" = 1 ]; then
        _claude_link_one "$1" "$2" 0 0 "$3"
    else
        _claude_link_one "$1" "$2" 0 0 "$3" >/dev/null 2>&1
    fi
}

# _claude_unsync_kind <skills|agents> <account kind dir> <verbose> — remove the
# symlinks sync made: raw target inside ~/.claude/<kind>/, or the same final
# target as the ~/.claude/<kind> entry of that name. Real files/dirs and links
# elsewhere are never touched. Counts into _cs_removed.
_claude_unsync_kind() {
    _cuk_src="$HOME/.claude/$1"
    _cuk_links="$(find "$2" -mindepth 1 -maxdepth 1 -type l 2>/dev/null | sort)"
    while IFS= read -r _cuk_l; do
        [ -n "$_cuk_l" ] || continue
        _cuk_n="${_cuk_l##*/}"
        case "$(readlink "$_cuk_l")" in
            "$_cuk_src"/*) ;;
            *)
                if [ ! -e "$_cuk_l" ] || [ ! -e "$_cuk_src/$_cuk_n" ]; then
                    continue
                fi
                _cuk_real=$(readlink -f "$_cuk_l")
                [ "$_cuk_real" = "$(readlink -f "$_cuk_src/$_cuk_n")" ] || continue
                [ "$1" = skills ] && [ -n "$_cws_root" ] &&
                    _skill_under_workspace "$_cuk_real" "$_cws_root" "$_cws_rroot" && continue
                ;;
        esac
        if rm -f "$_cuk_l"; then
            _cs_removed=$((_cs_removed + 1))
            [ "$3" = 1 ] && ux_info "  removed: $_cuk_l"
        else
            ux_error "  rm failed: $_cuk_l"
            _cs_fail=1
        fi
    done <<CUK_LINKS
$_cuk_links
CUK_LINKS
    return 0
}

# _claude_sync_hooks <plan|merge|remove> <dst settings.local.json> — counts into
# _cs_hooks. settings.json is never written: setup overwrites it from the SSOT.
_claude_sync_hooks() {
    [ -f "$HOME/.claude/settings.json" ] || return 0
    if [ -L "$2" ]; then
        ux_warning "  refuse: $2 is a symlink, not written"
        _cs_conflict=$((_cs_conflict + 1))
        return 0
    fi
    _csh_n=$(_claude_sync_py "$1" "$2")
    case "$_csh_n" in
        "" | *[!0-9]*)
            ux_error "  hook merge failed: $2"
            _cs_fail=1
            ;;
        *) _cs_hooks=$((_cs_hooks + _csh_n)) ;;
    esac
    return 0
}

# _claude_sync_run <sync|unsync> <plan|apply|list> "<kinds>" <verbose> [quiet]
# kinds is space-padded (" skills agents hooks "). quiet (setup) drops the
# header, the no-op notices and the summary of accounts that did not change.
# Totals: _cs_hooks_total. rc 1 only when a link or a write failed.
_claude_sync_run() {
    _cs_hooks_total=0
    if [ "$(_dotfiles_setup_mode_accounts)" = "single" ]; then
        [ -n "${5-}" ] || ux_info "internal mode - single account (~/.claude), nothing to sync"
        return 0
    fi
    if [ ! -d "$HOME/.claude" ]; then
        [ -n "${5-}" ] || ux_info "No $HOME/.claude - nothing to sync"
        return 0
    fi
    if [ -z "${5-}" ]; then
        ux_header "claude-accounts $1 - ~/.claude skills/agents/hooks into every account (#2525)"
        [ "$2" = plan ] && ux_info "Mode: dry-run (no files will be modified) - add --apply to make changes"
    fi
    _claude_ws_roots
    # zsh word-splitting parity (same reason as _claude_resolve_account)
    if [ -n "${ZSH_VERSION:-}" ]; then
        emulate -L sh
    fi
    _cs_total=0
    _cs_fail=0
    for _cs_acct in $(_claude_resolve_account --list); do
        _cs_cdir=$(_claude_resolve_account "$_cs_acct")
        if [ ! -d "$_cs_cdir" ]; then
            ux_warning "$_cs_acct: $_cs_cdir missing - run: claude-accounts setup"
            continue
        fi
        _cs_linked=0 _cs_skipped=0 _cs_conflict=0 _cs_hooks=0 _cs_removed=0 _cs_pdup=0
        [ "$2" = list ] && ux_section "$_cs_acct ($_cs_cdir)"
        for _cs_k in skills agents; do
            case "$3" in *" $_cs_k "*) ;; *) continue ;; esac
            if [ "$1" = unsync ]; then
                _claude_unsync_kind "$_cs_k" "$_cs_cdir/$_cs_k" "$4"
            else
                _cs_dupes=" "
                [ "${_cs_include_dupes:-0}" = 1 ] ||
                    _cs_dupes=$(_claude_sync_plugin_names "$_cs_k" "$_cs_cdir")
                _claude_sync_kind "$2" "$_cs_k" "$_cs_cdir/$_cs_k" "$4"
            fi
        done
        case "$3" in
            *" hooks "*)
                if [ "$1" = unsync ]; then
                    _claude_sync_hooks remove "$_cs_cdir/settings.local.json"
                elif [ "$2" = apply ]; then
                    _claude_sync_hooks merge "$_cs_cdir/settings.local.json"
                else
                    _claude_sync_hooks plan "$_cs_cdir/settings.local.json"
                fi
                ;;
        esac
        _cs_hooks_total=$((_cs_hooks_total + _cs_hooks))
        _cs_total=$((_cs_total + _cs_linked + _cs_hooks + _cs_removed))
        if [ "$2" = list ]; then
            ux_info "  hooks: $_cs_hooks pending"
        elif [ "$1" = unsync ]; then
            ux_info "$_cs_acct: removed=$_cs_removed hooks=$_cs_hooks"
        elif [ -z "${5-}" ] || [ $((_cs_linked + _cs_hooks)) -gt 0 ]; then
            ux_info "$_cs_acct: linked=$_cs_linked skipped=$_cs_skipped conflict=$_cs_conflict plugin-dup=$_cs_pdup hooks=$_cs_hooks"
        fi
    done
    if [ -z "${5-}" ] && [ "$2" != list ]; then
        if [ "$_cs_total" = 0 ]; then
            ux_info "Nothing to do: every account is in sync"
        elif [ "$2" = plan ]; then
            ux_info "Dry-run only: run 'claude-accounts sync --apply' to make these changes"
        else
            ux_success "Done"
        fi
    fi
    return "$_cs_fail"
}

# _claude_sync_main <sync|unsync> [args] — option parsing for both commands.
_claude_sync_main() {
    _csm_cmd="$1"
    shift
    _csm_mode=plan
    _csm_v=0
    _csm_only="skills,agents,hooks"
    _cs_include_dupes=0
    while [ $# -gt 0 ]; do
        case "$_csm_cmd:$1" in
            sync:--apply) _csm_mode=apply ;;
            sync:--list) _csm_mode=list ;;
            sync:--include-plugin-dupes) _cs_include_dupes=1 ;;
            *:--only)
                [ $# -ge 2 ] || { ux_error "--only requires a value"; return 1; }
                shift
                _csm_only="$1"
                ;;
            *:--only=*) _csm_only="${1#--only=}" ;;
            *:-v | *:--verbose) _csm_v=1 ;;
            *:-h | *:--help) _claude_accounts_help; return 0 ;;
            *) ux_error "Unknown option: $1"; _claude_accounts_help; return 1 ;;
        esac
        shift
    done
    [ "$_csm_cmd" = unsync ] && _csm_mode=apply
    _csm_kinds=" "
    _csm_rest="$_csm_only,"
    while [ -n "$_csm_rest" ]; do
        _csm_k="${_csm_rest%%,*}"
        _csm_rest="${_csm_rest#*,}"
        case "$_csm_k" in
            skills | agents | hooks) _csm_kinds="$_csm_kinds$_csm_k " ;;
            "") ;;
            *) ux_error "Unknown --only kind: $_csm_k (skills, agents, hooks)"; return 1 ;;
        esac
    done
    _claude_sync_run "$_csm_cmd" "$_csm_mode" "$_csm_kinds" "$_csm_v"
}

# claude_accounts_sync [--apply] [--only skills,agents,hooks] [--include-plugin-dupes] [-v] | --list
claude_accounts_sync() { _claude_sync_main sync "$@"; }

# claude_accounts_unsync [--only skills,agents,hooks] [-v]
claude_accounts_unsync() { _claude_sync_main unsync "$@"; }

# _claude_sync_setup — run by claude_accounts_init: read-only. A dry-run
# summary of what sync would add, then a hint; setup never links or writes for
# sync (plugin-dup filtering is a default, not a guarantee the user wants all).
_claude_sync_setup() {
    _cs_include_dupes=0
    _claude_sync_run sync plan " skills agents hooks " 0 quiet || return 0
    if [ "${_cs_total:-0}" -gt 0 ]; then
        ux_info "External ~/.claude skills/agents/hooks are not in every account yet - run: claude-accounts sync --apply"
    fi
    return 0
}
