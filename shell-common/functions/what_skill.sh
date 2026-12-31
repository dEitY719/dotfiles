#!/bin/sh
# shellcheck shell=bash
# shell-common/functions/what_skill.sh
# what-skill (#2599): search installed skills, list them per plugin (#2719), and
# import the skill table of a GitHub issue. Help: functions/what_skill_help.sh.

case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac

# Rows are "skill<TAB>description<TAB>url", read from (first one wins):
#   1. ~/.local/share/dotfiles/what_skill.local.tsv  local overlay, untracked
#   2. shell-common/data/what_skill.tsv              tracked: public data only
#   3. SKILL.md descriptions of lib/skill_sources.sh, no url, but a 4th field:
#      the plugin (repo directory)
#
# The workers run in subshells, so the lazily sourced libs and plain variables
# never reach the user's shell.

_what_skill_common() {
    printf '%s\n' "${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}"
}

_what_skill_local_tsv() {
    printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}"/dotfiles/what_skill.local.tsv
}

# Installed skills as rows; the description is the first sentence of the
# SKILL.md frontmatter "description" (plain, quoted or folded over lines).
_what_skill_installed() {
    _skill_workspace_dirs | awk '{
        name = $0; sub(/.*\//, "", name)
        # Anchored at the end: the workspace root may itself contain "skills".
        repo = $0; sub(/\/skills\/[^\/]+$/, "", repo); sub(/.*\//, "", repo)
        desc = ""; reading = 0; block = 0; n = 0; file = $0 "/SKILL.md"
        while ((getline line < file) > 0) {
            sub(/\r$/, "", line)
            if (++n == 1) { if (line != "---") break; continue }
            if (line == "---") break
            if (reading) {
                if (line !~ /^[ \t]/) break
                sub(/^[ \t]+/, "", line)
                desc = desc (desc == "" ? "" : " ") line
            } else if (sub(/^description:[ \t]*/, "", line)) {
                reading = 1
                block = (line ~ /^[>|][-+]?$/)
                desc = block ? "" : line
            }
        }
        close(file)
        # Only a quoted scalar loses its quotes: a plain one may end with one.
        q = substr(desc, 1, 1)
        if (!block && (q == "\"" || q == "\047")) {
            desc = substr(desc, 2)
            if (substr(desc, length(desc)) == q) desc = substr(desc, 1, length(desc) - 1)
            if (q == "\"") gsub(/\\"/, "\"", desc)
            else gsub(/\047\047/, "\047", desc)
        }
        # Not before a lower-case letter: "e.g. foo" does not end a sentence.
        if (match(desc, /\. [^a-z]/)) desc = substr(desc, 1, RSTART)
        gsub(/\t/, " ", desc)
        print name "\t" desc "\t\t" repo
    }'
}

# Every skill once, as "name\037description\037url\037plugin". The plugin is the
# repo name without "-skills", from the url or the installed clone; when the
# winning row names none, a row it hides may still tell. The separator is not a
# tab: "read" would merge an empty description with the url.
# Needs lib/skill_sources.sh. $1: shell-common.
_what_skill_rows() {
    _ws_local=$(_what_skill_local_tsv)
    {
        for _ws_file in "$_ws_local" "$1"/data/what_skill.tsv; do
            # Three fields only: the fourth belongs to the installed rows.
            [ ! -r "$_ws_file" ] || awk -F '\t' -v OFS='\t' '{ print $1, $2, $3 }' "$_ws_file"
        done
        _what_skill_installed
    } | awk -F '\t' '
    # .../plugins/<repo>/skills/<skill> or <host>/<owner>/<repo>/tree/<ref>/skills/<skill>
    function url_repo(link,   part, n) {
        sub(/[?#].*/, "", link); sub(/\/(SKILL\.md)?$/, "", link)
        if (!sub(/\/skills\/[^\/]+$/, "", link)) return ""
        n = split(link, part, "/")
        if (part[n - 1] == "plugins") return part[n]
        return part[6] ~ /^(tree|blob)$/ ? part[5] : ""
    }
    /^#/ || $1 == "" { next }
    {
        for (i = 1; i <= 4; i++) gsub(/[[:cntrl:]]/, " ", $i)
        label = url_repo($3)
        if (label == "") label = $4
        sub(/-skills$/, "", label)
        if (!($1 in plugin)) { order[++count] = $1; row[$1] = $1 "\037" $2 "\037" $3 }
        if (plugin[$1] == "") plugin[$1] = label
    }
    END { for (i = 1; i <= count; i++) print row[order[i]] "\037" plugin[order[i]] }'
}

_what_skill_search() (
    _ws_common=$(_what_skill_common)
    # shellcheck disable=SC1091
    . "$_ws_common/lib/skill_sources.sh" || exit 1
    # sh rules: an unquoted $pattern in "case" is a glob in zsh as well.
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    _ws_pat="$1"
    _ws_sep=$(printf '\037')
    _ws_found=1
    _ws_rows=$(_what_skill_rows "$_ws_common")
    # shellcheck disable=SC2034
    while IFS="$_ws_sep" read -r _ws_name _ws_desc _ws_url _ws_plugin; do
        [ -n "$_ws_name" ] || continue
        # shellcheck disable=SC2254
        case "$_ws_name" in
        $_ws_pat | *"$_ws_pat"*) ;;
        *) continue ;;
        esac
        _ws_found=0
        ux_bullet "$_ws_name: $_ws_desc"
        [ -z "$_ws_url" ] || ux_bullet_sub "$_ws_url"
    done <<EOF
$_ws_rows
EOF
    [ "$_ws_found" -eq 0 ] && exit 0
    ux_warning "No skill matches: $_ws_pat"
    _what_skill_help_usage
    exit 1
)

# No argument: one line per plugin. With one: the skills of each matching plugin.
_what_skill_list() (
    case "${1:-}" in
    -h | --help) what_skill_help ls; exit 0 ;;
    -*) ux_error "Unknown option: $1"; _what_skill_help_usage; exit 1 ;;
    esac
    [ $# -le 1 ] || { ux_error "One plugin at a time. Quote the pattern: what-skill 'gh-*' --list"; exit 1; }
    _ws_common=$(_what_skill_common)
    # shellcheck disable=SC1091
    . "$_ws_common/lib/skill_sources.sh" || exit 1
    # sh rules: an unquoted $pattern in "case" is a glob in zsh as well.
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    # Labels carry no "-skills", so the full repo name matches without it.
    _ws_pat="${1:-}"
    _ws_pat="${_ws_pat%-skills}"
    _ws_sep=$(printf '\037')
    # The leading 0 / 1 sorts "(no plugin)" last.
    _ws_rows=$(_what_skill_rows "$_ws_common" | awk -F '\037' '
        { line[NR] = $1 FS $2 FS $3; label[NR] = $4; size[$4]++ }
        END { for (i = 1; i <= NR; i++) {
            n = size[label[i]]
            print (label[i] == "" ? "1\037(no plugin)" : "0\037" label[i]) "\037" n (n == 1 ? " skill" : " skills") "\037" line[i]
        } }' | LC_ALL=C sort)
    if [ -z "$_ws_rows" ]; then
        ux_warning "No skills in the data sources yet"
        ux_info "Add some: what-skill add <issue-url>"
        exit 1
    fi
    _ws_last=""
    while IFS="$_ws_sep" read -r _ws_rank _ws_plugin _ws_size _ws_name _ws_desc _ws_url; do
        # "(no plugin)" is a heading, not a name: only its exact text picks it.
        [ -z "$_ws_pat" ] || [ "$_ws_rank" = 0 ] || [ "$_ws_pat" = "$_ws_plugin" ] || continue
        # shellcheck disable=SC2254
        case "$_ws_plugin" in
        $_ws_pat | *"$_ws_pat"*) ;;
        *) continue ;;
        esac
        if [ "$_ws_plugin" != "$_ws_last" ]; then
            _ws_last="$_ws_plugin"
            if [ -n "$_ws_pat" ]; then
                ux_section "$_ws_plugin ($_ws_size)"
            else
                ux_bullet "$_ws_plugin: $_ws_size"
            fi
        fi
        [ -n "$_ws_pat" ] || continue
        ux_bullet "$_ws_name: $_ws_desc"
        [ -z "$_ws_url" ] || ux_bullet_sub "$_ws_url"
    done <<EOF
$_ws_rows
EOF
    [ -z "$_ws_last" ] || exit 0
    ux_warning "No plugin matches: $1"
    ux_info "Plugins: what-skill --list"
    exit 1
)

# Issue body on stdin -> "skill<TAB>description" rows. The contract: a table
# row whose first cell is exactly **<skill>**, second cell the description.
# Everything else (header, separator, prose, extra columns) is ignored, "\|"
# is a literal pipe, and the first row of a repeated skill wins.
_what_skill_parse_table() {
    awk '/^ *\|/ {
        gsub(/\\\|/, "\001")
        split($0, cell, "|")
        for (i = 2; i <= 3; i++) {
            gsub(/\001/, "|", cell[i])
            gsub(/[[:cntrl:]]/, " ", cell[i])
            gsub(/^ +| +$/, "", cell[i])
        }
        if (cell[2] !~ /^\*\*[A-Za-z0-9][A-Za-z0-9._:-]*\*\*$/ || cell[3] == "") next
        name = substr(cell[2], 3, length(cell[2]) - 4)
        if (!seen[name]++) print name "\t" cell[3]
    }'
}

_what_skill_add_usage() {
    ux_info "Usage: what-skill add <issue-url|issue-number> [--repo <owner/repo>]"
}

_what_skill_add() (
    _ws_common=$(_what_skill_common)
    _ws_local=$(_what_skill_local_tsv)
    # shellcheck disable=SC1091
    . "$_ws_common/lib/gh_host.sh" || exit 1
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    _ws_ref=""
    _ws_repo=""
    while [ $# -gt 0 ]; do
        case "$1" in
        -R | --repo)
            [ -n "${2:-}" ] || { ux_error "--repo needs <owner/repo>"; exit 1; }
            _ws_repo="$2"
            shift
            ;;
        -h | --help)
            _what_skill_add_usage
            what_skill_help add
            exit 0
            ;;
        -*) ux_error "Unknown option: $1"; _what_skill_add_usage; exit 1 ;;
        *)
            [ -z "$_ws_ref" ] || { ux_error "One issue at a time"; exit 1; }
            _ws_ref="$1"
            ;;
        esac
        shift
    done
    [ -n "$_ws_ref" ] || { _what_skill_add_usage; exit 1; }

    case "$_ws_ref" in
    *://*/issues/*)
        [ -z "$_ws_repo" ] || { ux_error "--repo goes with an issue number; the URL already names its repo"; exit 1; }
        _ws_num="${_ws_ref##*/issues/}"
        _ws_num="${_ws_num%%[?#/]*}"
        # Host and repo from one URL (#1403); a host gh_host.sh does not know is an error.
        _ws_host=$(_gh_host_from_url "${_ws_ref%/issues/*}") || exit 1
        _ws_repo=$(_gh_parse_owner_repo_url "${_ws_ref%/issues/*}") || exit 1
        ;;
    *)
        _ws_num="${_ws_ref#\#}"
        _ws_repo="${_ws_repo:-${WHAT_SKILL_REPO:-}}"
        _ws_host="${WHAT_SKILL_HOST:-$(_gh_resolve_host)}"
        ;;
    esac
    case "$_ws_num" in '' | *[!0-9]*) ux_error "Not an issue URL or number: $_ws_ref"; exit 1 ;; esac
    case "$_ws_repo" in
    '') ux_error "Which repo? Pass --repo <owner/repo> or set WHAT_SKILL_REPO"; exit 1 ;;
    */*/* | /* | */ | *[!A-Za-z0-9._/-]*) ux_error "Not an <owner/repo>: $_ws_repo"; exit 1 ;;
    */*) ;;
    *) ux_error "Not an <owner/repo>: $_ws_repo"; exit 1 ;;
    esac
    ux_require gh "gh is not installed" || exit 1

    _ws_body=$(GH_HOST="$_ws_host" gh issue view "$_ws_num" --repo "$_ws_repo" --json body --jq .body) ||
        { ux_error "Could not read issue #$_ws_num of $_ws_repo on $_ws_host"; exit 1; }
    _ws_url="https://$_ws_host/$_ws_repo/issues/$_ws_num"
    _ws_rows=$(printf '%s\n' "$_ws_body" | _what_skill_parse_table)
    [ -n "$_ws_rows" ] || { ux_error "No skill rows (| **<skill>** | <description> |) in $_ws_url"; exit 1; }

    # This repo is public: only an issue of a PUBLIC github.com repo whose rows
    # do not name the GHES host may reach the tracked file. A failed visibility
    # lookup counts as not public.
    _ws_file="$_ws_local"
    _ws_ghes=$(_gh_ghes_host)
    if _gh_host_is_github_com "$_ws_host" &&
        [ "$(GH_HOST="$_ws_host" gh repo view "$_ws_repo" --json visibility --jq .visibility)" = PUBLIC ] &&
        { [ -z "$_ws_ghes" ] || ! printf '%s' "$_ws_rows" | grep -qiF -- "$_ws_ghes"; }; then
        _ws_file="$_ws_common"/data/what_skill.tsv
    fi
    mkdir -p "${_ws_file%/*}" && touch "$_ws_file" || exit 1

    _ws_new=$(printf '%s\n' "$_ws_rows" | WS_URL="$_ws_url" awk -F '\t' '
        FILENAME != "-" { have[$1] = 1; next }
        !($1 in have) { print $0 "\t" ENVIRON["WS_URL"] }' "$_ws_file" -)
    _ws_added=$(printf '%s' "$_ws_new" | grep -c .)
    _ws_skipped=$(($(printf '%s\n' "$_ws_rows" | wc -l) - _ws_added))
    if [ -n "$_ws_new" ]; then
        # A hand-edited last line without a newline must not swallow a row.
        [ -z "$(tail -c 1 "$_ws_file")" ] || printf '\n' >>"$_ws_file" || exit 1
        printf '%s\n' "$_ws_new" >>"$_ws_file" || exit 1
        ux_success "Added $_ws_added skill(s) to $_ws_file"
        # The overlay wins in search, so a tracked row can be hidden by it.
        if [ "$_ws_file" != "$_ws_local" ] && [ -r "$_ws_local" ]; then
            _ws_hidden=$(printf '%s\n' "$_ws_new" | awk -F '\t' '
                FILENAME != "-" { have[$1] = 1; next }
                $1 in have { printf "%s ", $1 }' "$_ws_local" -)
            [ -z "$_ws_hidden" ] || ux_warning "Search still shows the row of $_ws_local for: $_ws_hidden"
        fi
    fi
    [ "$_ws_skipped" -eq 0 ] ||
        ux_info "$_ws_skipped skill(s) already listed, left as they are (edit $_ws_file to change one)"
    [ "$_ws_added" -gt 0 ] || exit 0
    if [ "$_ws_file" = "$_ws_local" ]; then
        ux_info "Local overlay: no commit needed"
    else
        ux_info "Tracked public file, review it and commit it on a branch: git -C '${_ws_common%/*}' commit shell-common/data/what_skill.tsv"
    fi
)

what_skill() {
    case "${1:-}" in
    "" | -h | --help | help) what_skill_help ;;
    add)
        shift
        _what_skill_add "$@"
        ;;
    list | --list)
        shift
        _what_skill_list "$@"
        ;;
    -*)
        ux_error "Unknown option: $1"
        _what_skill_help_usage
        return 1
        ;;
    *)
        if [ $# -eq 2 ] && [ "$2" = --list ]; then
            _what_skill_list "$1"
            return
        fi
        if [ $# -gt 1 ]; then
            ux_error "One pattern at a time. Quote the pattern: what-skill 'better-*'"
            return 1
        fi
        _what_skill_search "$1"
        ;;
    esac
}

# zsh aborts on an unquoted glob that matches no file before the function runs.
if [ -n "${ZSH_VERSION-}" ]; then
    alias what-skill='noglob what_skill'
else
    alias what-skill='what_skill'
fi

# Help registry (#2135): skipped when sourced without util/help_registry.sh.
command -v _register_func >/dev/null 2>&1 || return 0
_register_func what_skill "Search installed skills: one-line description + detail link"
