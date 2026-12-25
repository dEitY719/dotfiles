#!/bin/sh
# shell-common/functions/ai_ask_help.sh

case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac

_ai_ask_help_summary() {
    ux_header "ai-ask — multi-harness opinion fan-out (#2587)"
    ux_info "Ask every AI harness CLI, in parallel, for an independent opinion on any subject."
    ux_section "Usage"
    ux_bullet "ai-ask --subject <name> --context <file|-> [--question <file|->] [--lanes <csv>] [--timeout <sec>]"
    ux_bullet "ai-ask --persist --dir <outputs-dir> --subject <name> [--repo <owner/repo>] [--summary <file>]"
    ux_bullet "ai-ask -h | --help"
    ux_section "Fan-out"
    ux_table_row "--subject" "run name, sanitized to [A-Za-z0-9._-]; run dir ${TMPDIR:-/tmp}/ai-ask/<subject>/"
    ux_table_row "--context" "material + conversation summary, attached verbatim ('-' = stdin)"
    ux_table_row "--question" "what to ask (default: claims, risks, agreement/disagreement)"
    ux_table_row "--lanes" "override the default lanes (csv)"
    ux_table_row "--timeout" "per-lane cap in seconds (default 540)"
    ux_bullet "default lanes: internal PC = every registered lane + DOTFILES_AI_ASK_EXTRA_LANES; other PCs = claude, codex, agy"
    ux_bullet "output: one '<lane>:ok' or '<lane>:skip<TAB><why>' line per lane, then 'outputs: <dir>' (<lane>.md files)"
    ux_bullet "an ok lane with a reply under 80 bytes becomes 'skip returned an empty opinion'"
    ux_bullet "a lane outside the registry runs only if DOTFILES_AI_ASK_EXTRA_LANES lists it (claude-compatible -p, read-only tools)"
    ux_bullet "tool stance: codex/claude read-only; agy --mode plan; hermes -t todo (no file/terminal/web tools); omp --no-tools (19.2+, older is skipped)"
    ux_bullet "partial: opencode/opencode-onprem --agent plan (no edits, shell still allowed)"
    ux_section "Persist"
    ux_bullet "files the finished run (no re-fan-out) as one issue on the internal GHES host"
    ux_bullet "repo: --repo, else DOTFILES_AI_ASK_PERSIST_REPO (shell-common/env/internal.local.sh)"
    ux_bullet "output: 'persist:ok <url>' or 'persist:skip<TAB><why>' (soft-fail, exit 1)"
    ux_section "Exit codes"
    ux_table_row "0" "at least one lane gave an opinion / issue created"
    ux_table_row "1" "every lane skipped / persist failed"
    ux_table_row "2" "usage error"
}

ai_ask_help() {
    case "${1:-}" in
    -h | --help | help | "") _ai_ask_help_summary ;;
    *) _ai_ask_help_summary ;;
    esac
}

# Help registry (#2135): skipped when sourced without util/help_registry.sh.
command -v _register_help >/dev/null 2>&1 || return 0
_register_help ai_ask_help "[AI] ai-ask — ask every AI harness CLI for an opinion on any subject" ai
