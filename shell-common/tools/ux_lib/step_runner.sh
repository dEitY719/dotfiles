#!/bin/sh
# shellcheck shell=bash
# (shebang per shell-common hook rule; the file is bash-only and only sourced)
# shellcheck disable=SC2034  # STEP_* are read by callers and by the hint/digest callbacks
#
# shell-common/tools/ux_lib/step_runner.sh: summary-mode step runner (#2126)
#
# One line per step; warnings/failures get detail + a fix hint; full
# sub-command output goes to a log file. On a terminal the label shows while the
# step runs and the result line replaces it (#2657). Shared by ./setup.sh and
# scripts/update-skills.sh (skills-sync) so both print the same contract.
#
# bash only, explicit source only — never auto-sourced (no interactive guard:
# its callers are non-interactive scripts). Needs ux_lib.sh (sourced below
# when the caller has not loaded it yet).
#
# API
#   step_init <log-prefix> <verbose>   verbose=1 streams everything; else log
#                                      to ${TMPDIR:-/tmp}/<prefix>-<ts>.log
#                                      (unwritable -> verbose fallback + warning)
#   step_run <label> <critical|optional|notice> <cmd...>
#                                      critical failure -> exit 1;
#                                      optional failure -> recorded, return 0;
#                                      notice: failure or warning lines are an
#                                      info block + summary mention, never a
#                                      warning or failure (#2343 F-9)
#   step_summary <name>                final tally line(s); removes $STEP_OUT
#
# Knobs (set by the caller)
#   STEP_NAME        abort message subject   (default: "작업")
#   STEP_RERUN       re-run command for non-script steps (default: "")
#   STEP_HINT_FN     on failure: "$STEP_HINT_FN" "<label>" prints extra hints
#                    (STEP_LAST_RC already holds the step's exit code)
#   STEP_DIGEST_FN   on success (exit 0): "$STEP_DIGEST_FN" "<label>" may set
#                    STEP_DIGEST from $STEP_OUT -> "✅ <label> (<t>s) — <digest>"
#                    (warning path: "⚠️ <label> (<t>s) — 경고 N줄 · <digest>", #2556;
#                    so it runs on every exit-0 step: keep it cheap, and any
#                    global it sets must stay valid when the step warned)
#                    and, on clean success only, STEP_DETAIL (newline-separated items) -> one dim,
#                    2-space indented ux_detail line per item under the
#                    success line, capped at STEP_DETAIL_MAX (#2337)
#   STEP_DETAIL_MAX  max detail lines per step (default 10); past it the last
#                    line becomes "... 외 N개". 0 / empty / non-numeric falls
#                    back to 10 — to show no detail, leave STEP_DETAIL empty
#   STEP_LOG_ALWAYS  1 (default) prints the log path in the summary even when
#                    all green; 0 prints it only on warnings/failures and
#                    deletes an all-green log
#
# Set by the step command itself
#   STEP_NOTE        notice level: short text for the step's line and for its
#                    entry in the summary, e.g. "실패 2건" (#2668)
#   STEP_PENDING     notice level: 1 = the non-zero exit means "not done yet",
#                    not a failure, so the line omits "(exit N)" (#2701)
#
# State (read by the caller)
#   STEP_LOG STEP_OUT STEP_VERBOSE STEP_TOTAL STEP_WARNED[] STEP_FAILED[]
#   STEP_NOTICED[]
#   STEP_LAST_RC     exit code of the most recent step_run

if ! command -v ux_detail >/dev/null 2>&1; then
    # shellcheck source=ux_lib.sh
    source "$(dirname "${BASH_SOURCE[0]}")/ux_lib.sh"
fi

# Plain defaults, never read from the environment: callers set the knobs after
# sourcing, and an exported STEP_DIGEST_FN / STEP_LOG_ALWAYS must not leak in.
STEP_VERBOSE=0
STEP_LOG=/dev/null
STEP_OUT=/dev/null
STEP_NAME=작업
STEP_RERUN=""
STEP_HINT_FN=""
STEP_DIGEST_FN=""
STEP_LOG_ALWAYS=1
STEP_DIGEST=""
STEP_DETAIL=""
STEP_DETAIL_MAX=10
STEP_NOTE=""
STEP_PENDING=0
STEP_LAST_RC=0
STEP_TOTAL=0
STEP_WARNED=()
STEP_FAILED=()
STEP_NOTICED=()

# Deciseconds since epoch into _STEP_NOW_DS (bash 5 EPOCHREALTIME; whole seconds otherwise).
_step_now_ds() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local t="${EPOCHREALTIME:-$SECONDS.0}" f
    t="${t/,/.}"
    f="${t#*.}"
    _STEP_NOW_DS=$((${t%.*} * 10 + ${f:0:1}))
}

step_init() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local prefix="$1"
    STEP_VERBOSE="${2:-0}"
    STEP_LOG=/dev/null
    STEP_OUT=/dev/null
    if [ "$STEP_VERBOSE" = 1 ]; then
        return 0
    fi
    # $$ keeps two runs started in the same second from sharing log/.step files.
    STEP_LOG="${TMPDIR:-/tmp}/${prefix}-$(date +%Y%m%d-%H%M%S)-$$.log"
    if ! { : >"$STEP_LOG"; } 2>/dev/null; then
        ux_warning "로그 파일을 만들 수 없음 ($STEP_LOG) — 전체 출력 모드로 전환합니다"
        STEP_VERBOSE=1
        STEP_LOG=/dev/null
        return 0
    fi
    STEP_OUT="${STEP_LOG}.step"
}

# _step_print_detail — STEP_DETAIL as ux_detail lines, at most STEP_DETAIL_MAX;
# an overflow replaces the last slot with "... 외 N개" (N = items not shown).
_step_print_detail() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local max="$STEP_DETAIL_MAX" items=() line i shown
    case "$max" in '' | *[!0-9]*) max=10 ;; esac
    # 10#: "08" is not an octal error; "00" is 0 and falls back like "0".
    max=$((10#$max))
    if [ "$max" -eq 0 ]; then max=10; fi
    while IFS= read -r line; do
        if [ -n "$line" ]; then items+=("$line"); fi
    done <<<"$STEP_DETAIL"
    shown=${#items[@]}
    if [ "$shown" -gt "$max" ]; then shown=$((max - 1)); fi
    for ((i = 0; i < shown; i++)); do ux_detail "${items[i]}"; done
    if [ "$shown" -lt ${#items[@]} ]; then ux_detail "... 외 $((${#items[@]} - shown))개"; fi
}

# _step_notice <label> <dt> <exit> <miss> <warns> — the notice-level outcome.
_step_notice() {
    # No zsh compat guard, as in step_run: it calls the hint hook.
    local label="$1" dt="$2" rc="$3" miss="$4" warns="$5" rc_note="" line
    if [ "$rc" -ne 0 ] && [ "$STEP_PENDING" != 1 ]; then rc_note=" (exit $rc)"; fi
    ux_info "$label ($dt) — 안내${rc_note}${STEP_NOTE:+ · $STEP_NOTE}${STEP_DIGEST:+ · $STEP_DIGEST}"
    if [ -n "$miss" ]; then ux_bullet_sub "$miss"; fi
    if [ -n "$warns" ]; then
        while IFS= read -r line; do
            ux_bullet_sub "${line#"${line%%[![:space:]]*}"}"
        done < <(head -n 10 <<<"$warns")
    fi
    if [ "$rc" -ne 0 ] && [ -n "$STEP_HINT_FN" ]; then "$STEP_HINT_FN" "$label" || true; fi
    STEP_NOTICED+=("$label${STEP_NOTE:+($STEP_NOTE)}")
}

# step_run <label> <critical|optional|notice> <cmd...>
step_run() {
    # No zsh compat guard: sh emulation would leak into the step command and hooks.
    local label="$1" level="$2" rc=0 t0 dt d miss="" warns suffix="" is_path=0 live=0
    shift 2
    if [ "${1#*/}" != "$1" ]; then is_path=1; fi
    STEP_TOTAL=$((STEP_TOTAL + 1))
    STEP_NOTE=""
    STEP_PENDING=0
    _step_now_ds
    t0=$_STEP_NOW_DS
    : >"$STEP_OUT"
    if [ "$STEP_VERBOSE" != 1 ] && [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; then
        live=1
        printf '%s%s 진행 중...%s' "$UX_DIM" "$label" "$UX_RESET"
    fi
    if [ "$is_path" = 1 ] && [ ! -x "$1" ]; then
        rc=127
        miss="스크립트가 없거나 실행 권한이 없음: $1"
    elif [ "$STEP_VERBOSE" = 1 ]; then
        "$@" || rc=$?
    else
        "$@" >"$STEP_OUT" 2>&1 || rc=$?
    fi
    STEP_LAST_RC=$rc
    if [ "$live" = 1 ]; then printf '\r\033[K'; fi # erase the running label
    {
        ux_info "=== [$label] $* (exit $rc) ==="
        cat "$STEP_OUT"
    } >>"$STEP_LOG" 2>&1
    _step_now_ds
    d=$((_STEP_NOW_DS - t0))
    dt="$((d / 10)).$((d % 10))s"

    if [ "$rc" -eq 0 ]; then
        # Claude CLI prints a permission notice on every plugin enable/install: log only (#2594).
        warns=$(grep -E '⚠|❌|^WARN:|^ERR:' "$STEP_OUT" |
            grep -Ev '^[[:space:]]*⚠ Review what [^[:space:]]+ can do:$' || true)
        # The digest is the step's result summary, so a warning must not hide it (#2556).
        STEP_DIGEST=""
        STEP_DETAIL=""
        if [ -n "$STEP_DIGEST_FN" ]; then
            "$STEP_DIGEST_FN" "$label" || { STEP_DIGEST=""; STEP_DETAIL=""; }
        fi
        if [ -z "$warns" ]; then
            if [ -n "$STEP_DIGEST" ]; then suffix=" — $STEP_DIGEST"; fi
            ux_success "$label ($dt)$suffix"
            if [ -n "$STEP_DETAIL" ]; then _step_print_detail; fi
            return 0
        fi
        if [ "$level" = notice ]; then
            _step_notice "$label" "$dt" 0 "" "$warns"
            return 0
        fi
        ux_warning "$label ($dt) — 경고 $(grep -c . <<<"$warns")줄${STEP_DIGEST:+ · $STEP_DIGEST}"
        while IFS= read -r line; do
            ux_bullet_sub "${line#"${line%%[![:space:]]*}"}"
        done < <(head -n 10 <<<"$warns")
        STEP_WARNED+=("$label")
        return 0
    fi

    if [ "$level" = notice ]; then
        STEP_DIGEST="" # success only; drop the previous step's
        _step_notice "$label" "$dt" "$rc" "$miss" ""
        return 0
    fi

    {
        ux_error "$label 실패 [$level] (exit $rc, $dt)"
        if [ -n "$miss" ]; then ux_bullet_sub "$miss"; fi
        if [ -s "$STEP_OUT" ]; then
            ux_bullet "로그 마지막 20줄:"
            while IFS= read -r line; do ux_bullet_sub "$line"; done < <(tail -n 20 "$STEP_OUT")
        fi
        ux_bullet "조치:"
        if [ "$is_path" = 1 ]; then
            ux_bullet_sub "상세 재현: bash -x $1"
        elif [ -n "$STEP_RERUN" ]; then
            ux_bullet_sub "상세 재현: $STEP_RERUN -v"
        fi
        if [ -n "$STEP_HINT_FN" ]; then "$STEP_HINT_FN" "$label" || true; fi
        if [ "$STEP_LOG" != /dev/null ]; then ux_bullet_sub "전체 로그: $STEP_LOG"; fi
    } >&2
    if [ "$level" = critical ]; then
        if [ "$STEP_OUT" != /dev/null ]; then rm -f "$STEP_OUT"; fi
        ux_error "critical 스텝 '$label' 실패 — $STEP_NAME 을 중단합니다. 위 조치 후 ${STEP_RERUN:-$STEP_NAME} 를 다시 실행하세요."
        exit 1
    fi
    STEP_FAILED+=("$label")
}

# step_summary <name>
step_summary() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local name="$1" notes=${#STEP_NOTICED[@]} notes_tally=""
    local ok=$((STEP_TOTAL - ${#STEP_WARNED[@]} - ${#STEP_FAILED[@]} - notes))
    if [ "$STEP_OUT" != /dev/null ]; then rm -f "$STEP_OUT"; fi
    ux_info ""
    if [ "$notes" -gt 0 ]; then notes_tally=" / 안내 ${notes}"; fi
    if [ $((ok + notes)) -eq "$STEP_TOTAL" ]; then
        if [ "$notes" -eq 0 ]; then
            ux_success "$name 완료: ${STEP_TOTAL}개 스텝 모두 정상"
        else
            ux_success "$name 완료: 총 ${STEP_TOTAL} / 성공 ${ok}${notes_tally}"
        fi
        if [ "$STEP_LOG_ALWAYS" != 1 ] && [ "$STEP_LOG" != /dev/null ]; then
            rm -f "$STEP_LOG"
            return 0
        fi
    else
        ux_warning "$name 완료(확인 필요): 총 ${STEP_TOTAL} / 성공 ${ok} / 경고 ${#STEP_WARNED[@]} / 실패 ${#STEP_FAILED[@]}${notes_tally}"
        if [ ${#STEP_WARNED[@]} -gt 0 ]; then ux_warning "경고 스텝: ${STEP_WARNED[*]}"; fi
        if [ ${#STEP_FAILED[@]} -gt 0 ]; then ux_error "실패 스텝(optional): ${STEP_FAILED[*]}"; fi
    fi
    if [ "$notes" -gt 0 ]; then ux_info "안내 스텝: ${STEP_NOTICED[*]}"; fi
    if [ "$STEP_LOG" != /dev/null ]; then ux_info "전체 로그: $STEP_LOG"; fi
}
