#!/bin/sh
# shellcheck shell=bash
# shell-common/tools/custom/lib/claude_accounts_sync.sh
# claude-accounts sync / unsync (issue #2525): external installers (GSD,
# graphify, ...) run without CLAUDE_CONFIG_DIR land only in ~/.claude. sync
# fans ~/.claude/skills/* (SKILL.md), ~/.claude/agents/*.md, ~/.claude/rules/*
# (*.md files and dirs) and the hooks of ~/.claude/settings.json that the SSOT
# claude/settings.json lacks out into every enabled account; unsync takes back
# exactly that. Rules are fanned out because a CLAUDE_CONFIG_DIR account does
# not load ~/.claude/rules.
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

# _claude_sync_py <plan|merge|remove> <dst settings.json> <manifest> —
# prints "<count> <pruned>"; empty stdout means it could not answer
# (shell-vs-python.md). --match "$_cs_match" when a name filter is set.
_claude_sync_py() {
    set -- "$1" "$HOME/.claude/settings.json" "${SHELL_COMMON:?}/../claude/settings.json" "$2" --manifest "$3"
    # Explicit branch, not ${_cs_match:+...}: zsh does not split that unless emulating sh.
    if [ -n "${_cs_match:-}" ]; then
        set -- "$@" --match "$_cs_match"
    fi
    (cd "$SHELL_COMMON/../tools/py" &&
        python3 -E -s -m dotfiles_tools.claude_accounts.hooks "$@")
}

# _claude_sync_mf <links|set-links> <manifest> — the per-account record of what
# sync made (#2530, manifest.py), "<kind>/<name><TAB><target>" lines. links:
# rc 1 = nothing recorded yet (synced before #2530), rc 2 = unreadable.
_claude_sync_mf() {
    (cd "${SHELL_COMMON:?}/../tools/py" &&
        python3 -E -s -m dotfiles_tools.claude_accounts.manifest "$1" "$2")
}

# _claude_sync_match <name> — true when no --match glob is set or name matches it.
_claude_sync_match() {
    [ -n "${_cs_match:-}" ] || return 0
    # shellcheck disable=SC2254 # the glob is the pattern
    case "$1" in $_cs_match) return 0 ;; esac
    return 1
}

# _claude_sync_plugin_names <skills|agents> <account dir> — space-padded names
# installed plugins provide (" a b "); " " when unknown (then nothing is filtered).
_claude_sync_plugin_names() {
    printf ' %s ' "$(cd "${SHELL_COMMON:?}/../tools/py" &&
        python3 -E -s -m dotfiles_tools.claude_accounts.plugins "$1" "$2/plugins" 2>/dev/null | tr '\n' ' ')"
}

# _cws_root / _cws_rroot come from _claude_ws_roots (claude_accounts_skills.sh).
# shellcheck disable=SC2154

# _claude_sync_kind <plan|apply|list> <skills|agents|rules> <account kind dir> <verbose>
# Counts into _cs_linked / _cs_skipped / _cs_conflict / _cs_pdup; _cs_fail=1 on a
# failed link. Names in _cs_dupes (plugin-provided) are skipped: linking them
# would add an un-namespaced duplicate of the plugin skill/agent.
_claude_sync_kind() {
    # -H: a symlinked ~/.claude/<kind> (dotfiles-managed) is listed, not skipped.
    _csk_entries="$(find -H "$HOME/.claude/$2" -mindepth 1 -maxdepth 1 2>/dev/null | sort)"
    while IFS= read -r _csk_e; do
        [ -n "$_csk_e" ] || continue
        _csk_n="${_csk_e##*/}"
        _claude_sync_match "$_csk_n" || continue
        case "$2" in
            skills) [ -f "$_csk_e/SKILL.md" ] || continue ;;
            rules)
                # A *.md file or a whole dir (rules/common/) linked as one unit;
                # dot entries (.git) are never rules.
                case "$_csk_n" in .*) continue ;; esac
                if [ ! -d "$_csk_e" ]; then
                    case "$_csk_n" in *.md) ;; *) continue ;; esac
                    [ -f "$_csk_e" ] || continue
                fi
                ;;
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
            # Only links this run made are recorded: an existing one is not ours.
            _cs_owned="$_cs_owned$2/$_csk_n	$_csk_real
"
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

# _claude_sync_records <sync|unsync> <plan|apply> "<kinds>" <verbose> — walk the
# manifest links (_cs_recorded) of one account (_cs_cdir). In scope (kind and
# --match): unsync removes the symlink; sync prunes it once its ~/.claude source
# is gone. Only a symlink still pointing at the recorded target is removed; real
# files/dirs and repointed links are left and forgotten. Out-of-scope and kept
# records go to _cs_keep. Counts into _cs_removed / _cs_pruned.
_claude_sync_records() {
    _cs_keep=""
    while IFS="	" read -r _csr_rel _csr_target; do
        [ -n "$_csr_rel" ] || continue
        _csr_link="$_cs_cdir/$_csr_rel"
        case "$3" in *" ${_csr_rel%%/*} "*) _csr_in=1 ;; *) _csr_in=0 ;; esac
        # A rules/ replaced by a symlink is the user's own fan-out: rm through it
        # would delete entries of the linked directory, so keep the record.
        if [ "$_csr_in" = 0 ] || ! _claude_sync_match "${_csr_rel#*/}" ||
            { [ "${_csr_rel%%/*}" = rules ] && [ -L "$_cs_cdir/rules" ]; } ||
            { [ "$1" = sync ] && [ -e "$HOME/.claude/$_csr_rel" ]; }; then
            _cs_keep="$_cs_keep$_csr_rel	$_csr_target
"
            continue
        fi
        # Gone, replaced, or repointed (link --force, by hand): no longer ours.
        if [ ! -L "$_csr_link" ] || [ "$(readlink "$_csr_link")" != "$_csr_target" ]; then
            continue
        fi
        if [ "$2" = plan ]; then
            _cs_pruned=$((_cs_pruned + 1))
            [ -n "$_cs_quiet" ] || ux_info "  would prune: $_csr_link"
        elif rm -f "$_csr_link"; then
            if [ "$1" = sync ]; then
                _cs_pruned=$((_cs_pruned + 1))
                [ "$4" = 1 ] && ux_info "  pruned: $_csr_link"
            else
                _cs_removed=$((_cs_removed + 1))
                [ "$4" = 1 ] && ux_info "  removed: $_csr_link"
            fi
        else
            ux_error "  rm failed: $_csr_link"
            _cs_keep="$_cs_keep$_csr_rel	$_csr_target
"
            _cs_fail=1
        fi
    done <<CSR_LINKS
$_cs_recorded
CSR_LINKS
    return 0
}

# _claude_unsync_kind <skills|agents> <account kind dir> <verbose> — fallback for
# an account synced before the manifest (#2530): remove the symlinks sync made,
# raw target inside ~/.claude/<kind>/, or the same final target as the
# ~/.claude/<kind> entry of that name. Real files/dirs and links elsewhere are
# never touched. Counts into _cs_removed.
_claude_unsync_kind() {
    _cuk_src="$HOME/.claude/$1"
    _cuk_links="$(find "$2" -mindepth 1 -maxdepth 1 -type l 2>/dev/null | sort)"
    while IFS= read -r _cuk_l; do
        [ -n "$_cuk_l" ] || continue
        _cuk_n="${_cuk_l##*/}"
        _claude_sync_match "$_cuk_n" || continue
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

# _claude_sync_hooks <plan|merge|remove> <dst settings.json> — counts into
# _cs_hooks. The account's settings.json is the only user-level file Claude Code
# reads; _claude_ensure_settings_copy keeps the recorded hooks when setup
# refreshes it from the SSOT (#2630).
# A missing ~/.claude/settings.json reads as no external hooks, so recorded
# hooks are still pruned or removed.
_claude_sync_hooks() {
    if [ -L "$2" ]; then
        ux_warning "  refuse: $2 is a symlink, not written"
        _cs_conflict=$((_cs_conflict + 1))
        return 0
    fi
    _csh_out=$(_claude_sync_py "$1" "$2" "$_cs_mf")
    _csh_n="${_csh_out% *}"
    _csh_p="${_csh_out#* }"
    case "$_csh_n:$_csh_p" in
        :* | *:| *[!0-9:]*)
            ux_error "  hook merge failed: $2"
            _cs_fail=1
            ;;
        *)
            _cs_hooks=$((_cs_hooks + _csh_n))
            _cs_pruned=$((_cs_pruned + _csh_p))
            ;;
    esac
    return 0
}

# _claude_sync_run <sync|unsync> <plan|apply|list> "<kinds>" <verbose> [quiet]
# kinds is space-padded (" skills agents rules hooks "). quiet (setup) drops the
# header, the no-op notices and the summary of accounts that did not change.
# Totals: _cs_hooks_total. rc 1 only when a link or a write failed.
_claude_sync_run() {
    _cs_hooks_total=0
    _cs_quiet="${5-}"
    if [ "$(_dotfiles_setup_mode_accounts)" = "single" ]; then
        [ -n "${5-}" ] || ux_info "internal mode - single account (~/.claude), nothing to sync"
        return 0
    fi
    if [ ! -d "$HOME/.claude" ]; then
        [ -n "${5-}" ] || ux_info "No $HOME/.claude - nothing to sync"
        return 0
    fi
    if [ -z "${5-}" ]; then
        ux_header "claude-accounts $1 - ~/.claude skills/agents/rules/hooks into every account (#2525)"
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
        _cs_pruned=0 _cs_owned=""
        _cs_mf="$_cs_cdir/.claude-accounts-sync.json"
        _cs_recorded=$(_claude_sync_mf links "$_cs_mf")
        _cs_mfrc=$?
        if [ "$_cs_mfrc" = 2 ]; then
            ux_error "  unreadable manifest, links left as is: $_cs_mf"
            _cs_fail=1
        fi
        [ "$2" = list ] && ux_section "$_cs_acct ($_cs_cdir)"
        if [ "$_cs_mfrc" = 0 ] && [ "$2" != list ]; then
            _claude_sync_records "$1" "$2" "$3" "$4"
        fi
        for _cs_k in skills agents rules; do
            case "$3" in *" $_cs_k "*) ;; *) continue ;; esac
            if [ "$1" = unsync ]; then
                # rules postdate the manifest, so there is no pre-#2530 fallback.
                [ "$_cs_mfrc" = 1 ] && [ "$_cs_k" != rules ] &&
                    _claude_unsync_kind "$_cs_k" "$_cs_cdir/$_cs_k" "$4"
            elif [ "$_cs_k" = rules ] && [ -L "$_cs_cdir/rules" ]; then
                # A linked rules/ (e.g. to ~/.claude/rules) is the user's own fan-out;
                # only a conflict when there is something to sync (and quiet setup,
                # run on every claude-accounts setup, stays silent).
                # One already resolving to ~/.claude/rules is in sync, not a conflict.
                if [ -d "$HOME/.claude/rules" ] && [ -z "$_cs_quiet" ] &&
                    [ "$(readlink -f "$_cs_cdir/rules")" != "$(readlink -f "$HOME/.claude/rules")" ]; then
                    ux_warning "  refuse: $_cs_cdir/rules is a symlink, not written"
                    _cs_conflict=$((_cs_conflict + 1))
                fi
            else
                # No plugin provides rules.
                _cs_dupes=" "
                [ "${_cs_include_dupes:-0}" = 1 ] || [ "$_cs_k" = rules ] ||
                    _cs_dupes=$(_claude_sync_plugin_names "$_cs_k" "$_cs_cdir")
                _claude_sync_kind "$2" "$_cs_k" "$_cs_cdir/$_cs_k" "$4"
            fi
        done
        # Nothing recorded and nothing made: leave the key absent, so unsync keeps
        # the pre-#2530 fallback for this account.
        if [ "$2" = apply ] && { [ "$_cs_mfrc" = 0 ] || { [ "$_cs_mfrc" = 1 ] && [ -n "$_cs_owned" ]; }; }; then
            printf '%s%s' "$_cs_keep" "$_cs_owned" | _claude_sync_mf set-links "$_cs_mf" || _cs_fail=1
        fi
        _cs_keep=""
        case "$3" in
            *" hooks "*)
                if [ "$1" = unsync ]; then
                    _claude_sync_hooks remove "$_cs_cdir/settings.json"
                elif [ "$2" = apply ]; then
                    _claude_sync_hooks merge "$_cs_cdir/settings.json"
                else
                    _claude_sync_hooks plan "$_cs_cdir/settings.json"
                fi
                ;;
        esac
        _cs_hooks_total=$((_cs_hooks_total + _cs_hooks))
        _cs_total=$((_cs_total + _cs_linked + _cs_hooks + _cs_removed + _cs_pruned))
        if [ "$2" = list ]; then
            ux_info "  hooks: $_cs_hooks pending"
        elif [ "$1" = unsync ]; then
            ux_info "$_cs_acct: removed=$_cs_removed hooks=$_cs_hooks"
        elif [ -z "${5-}" ] || [ $((_cs_linked + _cs_hooks + _cs_pruned)) -gt 0 ]; then
            ux_info "$_cs_acct: linked=$_cs_linked skipped=$_cs_skipped conflict=$_cs_conflict plugin-dup=$_cs_pdup hooks=$_cs_hooks pruned=$_cs_pruned"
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
    _csm_only="skills,agents,rules,hooks"
    _cs_include_dupes=0
    _cs_match=""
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
            *:--match)
                if [ $# -lt 2 ] || [ -z "$2" ]; then
                    ux_error "--match requires a glob"
                    return 1
                fi
                shift
                _cs_match="$1"
                ;;
            *:--match=?*) _cs_match="${1#--match=}" ;;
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
            skills | agents | rules | hooks) _csm_kinds="$_csm_kinds$_csm_k " ;;
            "") ;;
            *) ux_error "Unknown --only kind: $_csm_k (skills, agents, rules, hooks)"; return 1 ;;
        esac
    done
    _claude_sync_run "$_csm_cmd" "$_csm_mode" "$_csm_kinds" "$_csm_v"
}

# claude_accounts_sync [--apply] [--only skills,agents,rules,hooks] [--match <glob>] [--include-plugin-dupes] [-v] | --list
claude_accounts_sync() { _claude_sync_main sync "$@"; }

# claude_accounts_unsync [--only skills,agents,rules,hooks] [--match <glob>] [-v]
claude_accounts_unsync() { _claude_sync_main unsync "$@"; }

# _claude_sync_setup — run by claude_accounts_init: read-only. A dry-run
# summary of what sync would add, then a hint; setup never links or writes for
# sync (plugin-dup filtering is a default, not a guarantee the user wants all).
_claude_sync_setup() {
    _cs_include_dupes=0
    _cs_match=""
    _claude_sync_run sync plan " skills agents rules hooks " 0 quiet || return 0
    if [ "${_cs_total:-0}" -gt 0 ]; then
        ux_info "Accounts are out of sync with ~/.claude skills/agents/rules/hooks (missing or stale) - run: claude-accounts sync --apply"
    fi
    return 0
}
