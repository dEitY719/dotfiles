#!/bin/bash
# shell-common/tools/custom/gh_project_pat.sh
# gh-project-pat: PROJECT_BOARD_PAT 생성 안내 + 다중 저장소 Actions secret
# 등록/존재 확인 (issue #2064). Help: gh_project_pat_help.sh (guide 문구 SSOT).
#
# Thin dispatcher: host resolution + ux_lib rendering. Target listing, the PAT
# source/validity check and `gh secret set` (PAT on stdin only) live in the
# stdlib helper shell-common/tools/custom/lib/gh_project_pat.py, which prints
# tab-separated records (never the PAT) that _gh_project_pat_render shows.
#
# PATH executable since #2195 (~/.local/bin/gh-project-pat via config/symlinks.conf):
# it never changes the parent shell's state (docs/.ssot/command-delivery-model.md
# §3), so AI agents' non-interactive `bash -c 'gh-project-pat'` resolves it.
# functions/gh_project_pat.sh keeps the `gh_project_pat` / `gh-project-pat` names as a thin wrapper.

# readlink -f: resolve the ~/.local/bin symlink to find init.sh next to the source.
# shellcheck source=/dev/null
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/init.sh" || exit 1
# shellcheck source=/dev/null
DOTFILES_FORCE_INIT=1 . "${SHELL_COMMON}/lib/gh_host.sh"
# shellcheck source=/dev/null
DOTFILES_FORCE_INIT=1 . "${SHELL_COMMON}/functions/gh_project_pat_help.sh"

# Render helper records from stdin.
_gh_project_pat_render() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local tab kind a b c
    tab=$(printf '\t')
    while IFS="$tab" read -r kind a b c; do
        case "$kind" in
            host | owner | secret | mode) ux_info "$kind: $a" ;;
            target) ux_bullet "$a" ;;
            count) ux_info "대상 저장소: $a 개" ;;
            result)
                if [ "$b" = ok ]; then
                    [ "$c" != - ] || c="조회 실패"
                    ux_success "OK   $a (secret 기록됨, updated_at: $c)"
                else
                    ux_error "FAIL $a: $c"
                fi
                ;;
            pat_login) ux_success "PAT 유효 (login: $a)" ;;
            warning) ux_warning "$a" ;;
            set_summary) ux_info "합계: 성공 $a, 실패 $b" ;;
            status)
                case "$b" in
                    present) ux_success "present  $a" ;;
                    missing) ux_warning "missing  $a" ;;
                    *) ux_error "error    $a: $c" ;;
                esac
                ;;
            status_summary) ux_info "합계: present $a, missing $b, error $c" ;;
            error) ux_error "$a" ;;
        esac
    done
}

# Print field 2 of every record of kind $1 in helper output $2.
_gh_project_pat_field() {
    printf '%s\n' "$2" | awk -F '\t' -v k="$1" '$1 == k { print $2 }'
}

_gh_project_pat_guide() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local host=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --host)
                [ $# -ge 2 ] || { ux_error "--host 값이 필요합니다"; return 2; }
                host="$2"
                shift 2
                ;;
            --host=*)
                host="${1#--host=}"
                shift
                ;;
            *)
                ux_error "Unknown guide option: $1"
                return 2
                ;;
        esac
        [ -n "$host" ] || { ux_error "--host 값이 비어 있습니다"; return 2; }
    done
    [ -n "$host" ] || host=$(_gh_resolve_host)
    ux_header "PROJECT_BOARD_PAT 생성 (classic PAT, $host)"
    _gh_project_pat_help_rows_guide "$host"
}

gh_project_pat() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local sub="${1-}"
    local helper
    helper=${SHELL_COMMON}/tools/custom/lib/gh_project_pat.py
    local arg out rc host targets t mode pat_arg
    case "$sub" in
        "" | -h | --help | help)
            gh_project_pat_help
            return 0
            ;;
        guide | set | status) shift ;;
        *)
            ux_error "Unknown subcommand: $sub"
            ux_info "Try: gh-project-pat-help"
            return 2
            ;;
    esac
    for arg in "$@"; do
        case "$arg" in
            -h | --help)
                gh_project_pat_help "$sub"
                return 0
                ;;
        esac
    done
    [ "$sub" = guide ] && {
        _gh_project_pat_guide "$@"
        return $?
    }

    ux_require python3 "python3 not found" || return 1
    # argparse keeps the last --host, so a user-given one overrides this default.
    set -- --host "$(_gh_resolve_host)" "$@"
    out=$(python3 "$helper" "$sub" "$@")
    rc=$?
    printf '%s\n' "$out" | _gh_project_pat_render
    [ "$rc" = 0 ] || return "$rc"
    mode=$(_gh_project_pat_field mode "$out")
    if [ "$mode" != apply ]; then
        [ "$sub" = set ] && ux_info "dry-run: 쓰기 없음. 등록하려면 --apply 를 추가"
        return 0
    fi

    host=$(_gh_project_pat_field host "$out")
    targets=$(_gh_project_pat_field target "$out")
    pat_arg=$(_gh_project_pat_field pat_arg "$out")
    set -- --host "$host"
    [ -z "$pat_arg" ] || set -- "$@" "$pat_arg"
    while IFS= read -r t; do
        set -- "$@" --repo "$t"
    done <<EOF
$targets
EOF
    # Streamed, so warnings show before the writes. The renderer ignores Ctrl-C to print
    # the helper's own interrupt message.
    python3 "$helper" apply "$@" | {
        trap '' INT
        _gh_project_pat_render
    }
    return "${PIPESTATUS[0]}"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    gh_project_pat "$@"
fi
