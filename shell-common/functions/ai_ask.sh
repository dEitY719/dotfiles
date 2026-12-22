#!/bin/sh
# shellcheck shell=bash
case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac
# shell-common/functions/ai_ask.sh
# ai-ask — ask every AI harness CLI for an independent opinion on an
# arbitrary subject (design doc, issue, video, post), in parallel (#2587).
# The PR-shaped sibling is gh-verify:review-all; this one takes any context
# file and writes one opinion file per lane under ${TMPDIR:-/tmp}/ai-ask/.
#
# Reuses lib/ai_fanout.sh (ai_fanout_run) and lib/ai_cli_run.sh (_ai_cli_run)
# unmodified. Internal-PC-only gateway-wrapper lanes (DOTFILES_AI_ASK_EXTRA_LANES)
# are dispatched here, not in _ai_cli_run: that lib is vendored into public
# skill repos and must not learn internal lane names.
#
# Output is a parser contract (the orchestrator skill reads it): plain
# printf, no ux_lib. Usage errors go through ux_error on stderr.

# #1454/#1505 foreign-checkout guard — skills source this file standalone,
# exactly like gh_pr_review.sh (see that file for the rationale).
if [ -n "${ZSH_VERSION-}" ]; then
    _drg_self="$0"
elif [ -n "${BASH_VERSION-}" ]; then
    _drg_self="${BASH_SOURCE[0]-}"
else
    _drg_self=""
fi
_drg_helper="${SHELL_COMMON:-$HOME/dotfiles/shell-common}/lib/dotfiles_root.sh"
if [ -r "$_drg_helper" ]; then
    . "$_drg_helper" || true
fi
if command -v _dotfiles_root_guard_self >/dev/null 2>&1; then
    _dotfiles_root_guard_self "$_drg_self" "ai-ask"
else
    printf '[ai-ask] %s missing or did not define _dotfiles_root_guard_self — #1454 guard skipped (#724).\n' \
        "$_drg_helper" >&2
fi
unset _drg_self _drg_helper

# Same ux_error loading as gh_pr_review.sh (#2257): an already-defined one
# wins (a fan-out lane defines a plain one), else ux_lib, else plain stderr.
if ! command -v ux_error >/dev/null 2>&1; then
    _aak_ux_lib="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/ux_lib/ux_lib.sh"
    # shellcheck disable=SC1090
    [ -r "$_aak_ux_lib" ] && . "$_aak_ux_lib"
    unset _aak_ux_lib
    if ! command -v ux_error >/dev/null 2>&1; then
        ux_error() { printf '%s\n' "$1" >&2; }
    fi
fi

# CLI runner (+ registry), fan-out core, GHES host lookup, setup-mode policy.
for _aak_lib in \
    "${SHELL_COMMON:-$HOME/dotfiles/shell-common}/lib/ai_cli_run.sh" \
    "${SHELL_COMMON:-$HOME/dotfiles/shell-common}/lib/ai_fanout.sh" \
    "${SHELL_COMMON:-$HOME/dotfiles/shell-common}/lib/gh_host.sh" \
    "${SHELL_COMMON:-$HOME/dotfiles/shell-common}/util/setup_mode_read.sh"; do
    # shellcheck disable=SC1090
    if [ ! -r "$_aak_lib" ] || ! . "$_aak_lib"; then
        ux_error "[ai-ask] could not load $_aak_lib (#2587)"
        unset _aak_lib
        return 1
    fi
done
unset _aak_lib

# Opinions shorter than this are a CLI that exited 0 without answering.
_AI_ASK_MIN_OPINION_BYTES=80

_ai_ask_usage_error() {
    ux_error "ai-ask: $1 (see: ai-ask --help)"
    return 2
}

# Subject -> [A-Za-z0-9._-]; all-dot names (., ..) are rejected by callers
# because they would escape the run root. Non-ASCII input also gets a
# checksum, else two Korean names of equal length share one run dir.
_ai_ask_subject() {
    # Capped: a long non-ASCII name would otherwise pass the 255-byte limit.
    printf '%s' "${1-}" | tr -c 'A-Za-z0-9._-' '-' | cut -c1-100 | tr -d '\n'
    if [ -n "$(printf '%s' "${1-}" | LC_ALL=C tr -d '\000-\177')" ]; then
        printf -- '-%s' "$(printf '%s' "$1" | cksum | cut -d' ' -f1)"
    fi
}

# Default lanes by setup-mode policy (never a raw mode compare, #2158).
_ai_ask_default_lanes() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local _extra
    if [ "$(_dotfiles_setup_mode_ai_lanes)" = internal ]; then
        _extra=$(printf '%s' "${DOTFILES_AI_ASK_EXTRA_LANES-}" | tr -d ' \t')
        printf '%s%s\n' "$(_ai_cli_names ,)" "${_extra:+,$_extra}"
    else
        # A fixed public subset, not the registry (ai_cli_run.bats guards
        # against a second copy of the full allow-list).
        printf '%s\n' claude,codex,agy
    fi
}

# _ai_ask_lane <rundir> <lane> — one fan-out lane: write <lane>.md in <rundir>.
# Runs inside the per-lane bash that ai_fanout_run starts (cwd = <rundir>).
# The reply is staged in <lane>.md.tmp and renamed only once it passes the
# opinion gate, so the run dir holds only accepted opinions (exactly what
# --persist files); a failure's stderr becomes ai_fanout_run's skip reason.
_ai_ask_lane() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local dir="$1" lane="$2" out rc
    # ':' is not portable in file names.
    out="$dir/$(printf '%s' "$lane" | tr ':' '.').md"
    if _ai_cli_is_known "$lane"; then
        # Tool stance is _ai_cli_run's, per lane, with the run dir as workdir
        # (see its comment for which lanes are enforced, partial or not, #2591).
        _ai_cli_require "$lane" &&
            _ai_cli_run "$lane" "$dir/prompt.md" "" "" "$dir" \
                "첨부 파일의 지시사항에 따라 의견을 줘." >"$out.tmp"
    elif case ",$(printf '%s' "${DOTFILES_AI_ASK_EXTRA_LANES-}" | tr -d ' \t')," in *",$lane,"*) false ;; *) true ;; esac then
        # Only declared gateway wrappers run: never an arbitrary PATH command.
        ux_error "not an ai-ask lane: '$lane' (registered lanes or DOTFILES_AI_ASK_EXTRA_LANES)"
        false
    elif command -v "$lane" >/dev/null 2>&1; then
        # Internal gateway wrapper: a claude-compatible CLI, read-only stance.
        _ai_cli_timeout "${GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC:-540}" "$lane" -p \
            --disallowedTools "Bash,Edit,Write,NotebookEdit,WebFetch,WebSearch" \
            <"$dir/prompt.md" >"$out.tmp"
    else
        ux_error "Required CLI '$lane' not found in PATH"
        false
    fi || {
        rc=$?
        rm -f "$out.tmp"
        return "$rc"
    }
    # Opinion gate: exit 0 with a near-empty reply is not an opinion.
    if [ "$(wc -c <"$out.tmp")" -lt "$_AI_ASK_MIN_OPINION_BYTES" ]; then
        rm -f "$out.tmp"
        ux_error "returned an empty opinion"
        return 1
    fi
    mv -f "$out.tmp" "$out"
}

# _ai_ask_write_prompt <rundir> <has-question> — instruction + context + question.
_ai_ask_write_prompt() {
    {
        cat <<'EOF'
# Instructions

You are one of several independent AI reviewers. Read the context below and
give your own opinion on the question: your main claims, the risks or gaps
you see, and where you agree or disagree with the positions in the context.
Do not use tools or read files; everything you need is in this prompt.
Reply in the language of the question.

# Context

EOF
        cat "$1/context.txt"
        printf '\n# Question\n\n'
        if [ -n "$2" ]; then
            cat "$1/question.txt"
        else
            printf '%s\n' "위 자료에 대한 독립적인 의견을 줘: 핵심 주장, 위험 요소, 동의/반대 지점."
        fi
    } >"$1/prompt.md"
}

_ai_ask_fanout() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local subject="" ctx="" q="" lanes="" sec=540 dir res
    local fn_dir="${SHELL_COMMON:-$HOME/dotfiles/shell-common}/functions"
    while [ "$#" -gt 0 ]; do
        case "$1" in
        --subject | --context | --question | --lanes | --timeout)
            [ "$#" -ge 2 ] || {
                _ai_ask_usage_error "$1 needs a value"
                return
            }
            case "$1" in
            --subject) subject="$2" ;;
            --context) ctx="$2" ;;
            --question) q="$2" ;;
            --lanes) lanes=$(printf '%s' "$2" | tr -d ' \t') ;;
            --timeout) sec="$2" ;;
            esac
            shift 2
            ;;
        *)
            _ai_ask_usage_error "unknown argument '$1'"
            return
            ;;
        esac
    done
    subject=$(_ai_ask_subject "$subject")
    case "$subject" in *[!.]*) ;; *) subject="" ;; esac
    [ -n "$subject" ] || {
        _ai_ask_usage_error "--subject is required (letters, digits, . _ -)"
        return
    }
    [ -n "$ctx" ] || {
        _ai_ask_usage_error "--context is required"
        return
    }
    if [ "$ctx" = - ] && [ "$q" = - ]; then
        _ai_ask_usage_error "only one of --context/--question may be '-'"
        return
    fi
    if [ "$ctx" != - ] && [ ! -r "$ctx" ]; then
        _ai_ask_usage_error "context file not readable: $ctx"
        return
    fi
    if [ -n "$q" ] && [ "$q" != - ] && [ ! -r "$q" ]; then
        _ai_ask_usage_error "question file not readable: $q"
        return
    fi
    case "$sec" in "" | *[!0-9]*) sec=0 ;; esac
    [ "$sec" -gt 0 ] || {
        _ai_ask_usage_error "--timeout must be a positive integer"
        return
    }
    [ -n "$lanes" ] || lanes=$(_ai_ask_default_lanes)
    # Validate before the cleanup below deletes the previous run's opinions
    # (ai_fanout_run would reject these only afterwards).
    case ",$lanes," in *[!A-Za-z0-9_:,-]* | *,,*)
        _ai_ask_usage_error "invalid lane list '$lanes'"
        return
        ;;
    esac
    if [ -n "$(printf '%s\n' "$lanes" | tr ',' '\n' | sort | uniq -d)" ]; then
        _ai_ask_usage_error "lane repeated in '$lanes'"
        return
    fi

    dir="${TMPDIR:-/tmp}/ai-ask/$subject"
    mkdir -p "$dir" || {
        ux_error "ai-ask: cannot create $dir"
        return 1
    }
    # Shared /tmp: never delete or write through a planted symlink, and keep
    # the attached conversation private.
    if [ -L "${dir%/*}" ] || [ ! -O "${dir%/*}" ] || [ -L "$dir" ] || [ ! -O "$dir" ] ||
        ! chmod 700 "$dir"; then
        ux_error "ai-ask: unsafe run dir (symlink or not yours): $dir"
        return 1
    fi
    # Read inputs before the cleanup: they may be the previous run's own files.
    cat -- "$ctx" >"$dir/.context" || return 1
    if [ -n "$q" ]; then
        cat -- "$q" >"$dir/.question" || return 1
    fi
    # A rerun of the same subject replaces the previous run's files.
    rm -f "$dir"/*.md "$dir"/*.txt "$dir"/*.tmp
    mv -f "$dir/.context" "$dir/context.txt" || return 1
    if [ -n "$q" ]; then
        mv -f "$dir/.question" "$dir/question.txt" || return 1
    fi
    # codex exec refuses a cwd outside a git repo, and the run dir is its cwd.
    git init -q "$dir" >/dev/null 2>&1 || :
    _ai_ask_write_prompt "$dir" "$q"

    # Subshell: the inner-cap export must not leak into the caller's shell.
    # Each lane is a fresh bash that sources this file; ai_fanout_run
    # discards lane stdout, so the lane writes its own opinion file.
    # shellcheck disable=SC2016  # $1.. belong to the inner bash
    res=$(
        export GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC="$sec"
        ai_fanout_run "$dir" "$sec" "$lanes" \
            env DOTFILES_FORCE_INIT=1 NO_COLOR=1 bash -c 'ux_error() { printf "%s\n" "$1" >&2; }
. "$2" || exit 1
set -- "$1" "$3"
_ai_ask_lane "$@"' ai-ask "$dir" \
            "$fn_dir"/ai_ask.sh
    ) || return

    printf '%s\n' "$res"
    printf 'outputs: %s\n' "$dir"
    # Lane names hold no tab, so this matches only "<lane>:ok" lines.
    printf '%s\n' "$res" | grep -q '^[^	]*:ok$'
}

_ai_ask_persist() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local dir="" subject="" repo="${DOTFILES_AI_ASK_PERSIST_REPO-}" summary=""
    local host body err url f name n=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
        --persist) shift ;;
        --dir | --subject | --repo | --summary)
            [ "$#" -ge 2 ] || {
                _ai_ask_usage_error "$1 needs a value"
                return
            }
            case "$1" in
            --dir) dir="$2" ;;
            --subject) subject="$2" ;;
            --repo) repo="$2" ;;
            --summary) summary="$2" ;;
            esac
            shift 2
            ;;
        *)
            _ai_ask_usage_error "unknown argument '$1'"
            return
            ;;
        esac
    done
    # Raw subject: it is only the issue title here, never a path.
    [ -n "$subject" ] || {
        _ai_ask_usage_error "--subject is required"
        return
    }
    [ -n "$dir" ] || {
        _ai_ask_usage_error "--dir is required"
        return
    }
    # Exactly owner/repo: a HOST/ or URL form would override GH_HOST and could
    # publish the run to github.com.
    case "$repo" in
    *:* | */*/* | /* | */) repo="" ;;
    */*) ;;
    *) repo="" ;;
    esac
    [ -n "$repo" ] || {
        _ai_ask_usage_error "--repo or DOTFILES_AI_ASK_PERSIST_REPO must be set to owner/repo"
        return
    }
    if [ -n "$summary" ] && [ ! -r "$summary" ]; then
        _ai_ask_usage_error "summary file not readable: $summary"
        return
    fi
    if [ ! -d "$dir" ]; then
        printf 'persist:skip\t%s\n' "no such run dir: $dir"
        return 1
    fi
    # Only an ai-ask run dir: --dir . in a repo must not publish its docs.
    if [ ! -f "$dir/context.txt" ]; then
        printf 'persist:skip\t%s\n' "not an ai-ask run dir (no context.txt): $dir"
        return 1
    fi
    host=$(_gh_ghes_host)
    if [ -z "$host" ]; then
        printf 'persist:skip\t%s\n' "GHES host unknown (set DOTFILES_GHES_HOST)"
        return 1
    fi
    body=$(mktemp "${TMPDIR:-/tmp}/ai-ask-body.XXXXXX") || return 1
    err="$body.err"
    {
        if [ -n "$summary" ]; then
            printf '## Summary\n\n'
            cat "$summary"
            printf '\n'
        fi
        for f in "$dir"/*.md; do
            [ -f "$f" ] || continue
            # A summary saved in the run dir is not an opinion.
            [ -n "$summary" ] && [ "$f" -ef "$summary" ] && continue
            name="${f##*/}"
            name="${name%.md}"
            [ "$name" = prompt ] && continue
            n=$((n + 1))
            printf '\n## %s\n\n' "$name"
            cat "$f"
            printf '\n'
        done
    } >"$body"
    if [ "$n" -eq 0 ]; then
        rm -f "$body"
        printf 'persist:skip\t%s\n' "no opinions in $dir"
        return 1
    fi
    # Soft-fail: a gh error is reported, never aborts the caller's shell.
    if url=$(GH_HOST="$host" gh issue create --repo "$repo" \
        --title "ai-ask: $subject" --body-file "$body" 2>"$err"); then
        rm -f "$body" "$err"
        printf 'persist:ok %s\n' "$url"
        return 0
    fi
    printf 'persist:skip\t%s\n' "$(tr '\t' ' ' <"$err" | sed -n '/[^[:space:]]/{p;q;}')"
    rm -f "$body" "$err"
    return 1
}

ai_ask() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local _a
    for _a in "$@"; do
        case "$_a" in
        -h | --help)
            # Standalone source (skills) has no auto-loaded help file.
            _a="${SHELL_COMMON:-$HOME/dotfiles/shell-common}/functions"
            # shellcheck disable=SC1091
            command -v ai_ask_help >/dev/null 2>&1 ||
                DOTFILES_FORCE_INIT=1 . "$_a"/ai_ask_help.sh
            ai_ask_help
            return 0
            ;;
        --persist)
            _ai_ask_persist "$@"
            return
            ;;
        esac
    done
    _ai_ask_fanout "$@"
}

# Help registry (#2135): skipped when sourced without util/help_registry.sh.
command -v _register_func >/dev/null 2>&1 || return 0
_register_func ai_ask "Ask every AI harness CLI for an opinion on any subject"
