#!/bin/sh
# shell-common/functions/what_skill_help.sh
# Help for what-skill (functions/what_skill.sh, #2599, #2719).

case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac

_what_skill_help_usage() {
    ux_info "Usage: what-skill <pattern> | list [<plugin>] | add <issue-url|issue-number> [--repo <owner/repo>] | -h"
}

_what_skill_help_summary() {
    _what_skill_help_usage
    ux_bullet "Find a skill by name: one-line description + detail link"
    ux_bullet_sub "Quote a glob: what-skill 'better-*'"
    ux_bullet "sections"
    ux_bullet_sub "search: patterns, zsh quoting, exit codes"
    ux_bullet_sub "list: skills per plugin (what-skill-help ls)"
    ux_bullet_sub "add: import the skill table of an issue"
    ux_bullet_sub "data: where rows come from"
    ux_bullet "details: what-skill-help [section|--list|--all]"
}

_what_skill_help_list_sections() {
    ux_bullet "sections"
    ux_bullet_sub "search"
    ux_bullet_sub "list (what-skill-help ls)"
    ux_bullet_sub "add"
    ux_bullet_sub "data"
}

_what_skill_help_rows_search() {
    ux_table_row "what-skill 'better-*'" "Glob" "Skills whose whole name matches the glob"
    ux_table_row "what-skill commit" "Substring" "Skills whose name contains the text"
    ux_table_row "quoting" "zsh / bash" "Quote globs. Unquoted, zsh stops with 'no matches found' (the interactive alias turns that off with noglob) and bash expands matching file names"
    ux_table_row "what-skill '*add*'" "Reserved" "add, list and help are subcommands: search those words with a glob (what-skill 'list*')"
    ux_table_row "exit code" "0 / 1" "0 on a match; 1 plus the usage line when nothing matches"
}

_what_skill_help_rows_list() {
    ux_table_row "what-skill --list" "Overview" "One line per plugin with its number of skills; same as what-skill list"
    ux_table_row "what-skill <plugin> --list" "Detail" "Its skills with description and link; also --list <plugin> and list <plugin>. A name that two plugins share counts once, under its first source"
    ux_table_row "<plugin>" "Glob / substring" "The repo name, with or without -skills; gh lists every gh-* plugin"
    ux_table_row "(no plugin)" "Group" "Skills whose rows name no plugin repo, listed last"
    ux_table_row "exit code" "0 / 1" "1 when no plugin matches or there is no skill at all"
}

_what_skill_help_rows_add() {
    ux_table_row "what-skill add <issue-url>" "URL" "Read the issue with gh and append its skill rows"
    ux_table_row "what-skill add 7 --repo <owner/repo>" "Number" "Defaults: WHAT_SKILL_REPO, WHAT_SKILL_HOST (else this PC's GitHub host)"
    ux_table_row "| **<skill>** | <description> |" "Row format" "Any table in the body; header, separator and other rows are ignored, \\| is a literal pipe"
    ux_table_row "already listed" "Skip" "A skill already in the target file is left as it is"
}

_what_skill_help_rows_data() {
    ux_table_row "what_skill.local.tsv" "Local" "In XDG_DATA_HOME/dotfiles (default .local/share under home): untracked, wins over the tracked file; GHES and private-repo issues are written here"
    ux_table_row "what_skill.tsv" "Tracked" "shell-common/data: public data only; issues of a public github.com repo are written here, then commit it on a branch"
    ux_table_row "SKILL.md" "Fallback" "Skills cloned under WORKSPACE_ROOT (default: the skills workspace in para/project) without a row show the first sentence of their description; plugins without a clone are not listed"
}

_what_skill_help_full() {
    _what_skill_help_usage
    ux_section "search"
    _what_skill_help_rows_search
    ux_section "list"
    _what_skill_help_rows_list
    ux_section "add"
    _what_skill_help_rows_add
    ux_section "data"
    _what_skill_help_rows_data
}

what_skill_help() {
    case "${1:-}" in
    "" | -h | --help | help) _what_skill_help_summary ;;
    --list | list | section | sections) _what_skill_help_list_sections ;;
    --all | all) _what_skill_help_full ;;
    search) _what_skill_help_rows_search ;;
    # "list" above is the standard help argument that lists the sections.
    ls) _what_skill_help_rows_list ;;
    add) _what_skill_help_rows_add ;;
    data) _what_skill_help_rows_data ;;
    *)
        ux_error "Unknown what-skill-help section: $1"
        ux_info "Try: what-skill-help --list"
        return 1
        ;;
    esac
}

alias what-skill-help='what_skill_help'

# Help registry (#2135): skipped when sourced without util/help_registry.sh.
command -v _register_help >/dev/null 2>&1 || return 0
_register_help what_skill_help "[AI] Search installed skills by name (what-skill)" ai
