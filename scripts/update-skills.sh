#!/bin/bash

# scripts/update-skills.sh: skills 업데이트와 drift 점검을 한 번에 실행 (#1825, #1903, #2344, #2366)
#
#   1. claude/plugin/git-clone-skills.sh      — manifest 의 누락 repo clone (idempotent, --dry-run 만 전달)
#   2. claude/plugin/git-pull-skills.sh "$@"  — workspace repo pull
#   2b. claude/plugin/git-subtree-pull-skills.sh — opt-in (SKILLS_SYNC_SUBTREE_PULL=1, #2550):
#                                               monorepo plugins/<repo> 에 upstream 변경을 로컬 merge (push 안 함)
#   3. claude/setup.sh                        — 계정 디렉토리 링크 + 남은 평면 스킬 링크 정리
#                                               (스킬 자체는 4·5단계 plugin store 에서 로드)
#   4. claude/plugin/update-plugins.sh        — Claude Code plugin store 갱신
#                                               (marketplace update + plugin update)
#   5. claude/plugin/restore.sh --all-accounts --check — 읽기 전용 설치·비활성 drift 경고 (전체 활성 계정)
#   6. scripts/setup-skills-ssot.sh           — OpenCode/Codex/agy 합성 + Hermes external_dirs (#1829)
#   --restore 시 4a. restore.sh --all-accounts — 전체 활성 계정(CLAUDE_ENABLED_ACCOUNTS)에 누락 항목
#                                               add/install + 비활성 항목 enable, update 전에 실행 (#2514)
#   5단계 뒤: 어느 manifest 에도 없는 workspace marketplace repo 경고 + skills-register 안내 (#2443)
#            (plugin 이름 충돌이면 ignore overlay 안내만; restore 영구 실패는 재실행 대신 조치 명령, #2453)
#   1단계 전: internal PC 의 claude/plugin/company/ 를 origin/main 으로 갱신 (#2446)
#
# 4·5단계가 필요한 이유: Claude Code 는 workspace clone 이 아니라 plugin store
# (plugins/marketplaces, plugins/cache/<mkt>/<plugin>/<ver>) 에서 스킬을 로드한다.
# 2단계 pull 만으로는 설치도 설치 버전 갱신도 일어나지 않는다. 설치는 느리고 인증을
# 요구하므로 기본은 5단계의 읽기 전용 점검만 한다. --restore 는 3단계가 계정 plugins
# 링크를 맞춘 뒤, update 전에 명시적으로 설치를 수행한다.
#
# 출력 (#2126): 기본은 요약 모드 — shared step runner
# (shell-common/tools/ux_lib/step_runner.sh) 로 스텝당 1줄, 경고/실패만 상세,
# 전체 출력은 ${TMPDIR:-/tmp}/skills-sync-<ts>.log (경고/실패 시에만 경로 표시).
# -v / --verbose 또는 SKILLS_SYNC_VERBOSE=1 이면 하위 스크립트 출력을 전부 흘린다.
# -v 는 여기서 소비하고 2단계로 넘기지 않는다.
#
# 종료 코드: 1·2·3·6단계 실패는 즉시 비0 종료 (critical). 선택 설치·갱신·점검 실패는 이후
# 단계를 막지 않고 (optional), 마지막에 그중 첫 비0 종료 코드로 끝난다. git-pull
# 옵션은 2단계로 전달되고, clone/restore/update-plugins 단계에는 --dry-run 만
# 전달된다. --dry-run 이 있으면 clone/pull/restore/update-plugins dry-run 만
# 실행하고 합성은 건너뛴다. claude CLI 가 없는 PC 에서 4단계는 실패가 아닌
# 건너뜀이다 (restore.sh --skip-without-claude).
#
# --only <step> 은 한 스텝만 실행한다 (clone pull subtree-pull setup restore-plugins
# update-plugins restore-check ssot; 예: skills-sync --only restore-check).
# 인자는 부작용 전에 검증한다 — 위 옵션과 git-pull-skills 옵션
# (--all-branches, --target) 외는 exit 2, 스텝 이름이면 --only 를 안내한다.
# 요약 끝에 repo 갱신 수와 플러그인 갱신 수가 어긋난 이유를 한 줄 덧붙인다.
# --upstream-status 는 2b 스크립트 --status (읽기 전용 표) 만 실행하고 끝난다. --plugin,
# --on-conflict, --yes, --plugin-test 는 2b 로만 전달되며 subtree-pull 스텝을 켠다 (#2561).
# 서브커맨드 (#2573): upstream = --upstream-status, upstream pull <repo>.. = --only
# subtree-pull --plugin <repo>,.., upstream pull [--all] = --only subtree-pull --all-plugins
# (#2588: bare pull = --all — every plugin whose upstream is ahead).
# --adopt = --on-conflict upstream, --keep-local = --on-conflict ours, --force-adopt 는
# 로컬 전용 변경까지 덮어쓴다 (--yes 로는 그 확인을 건너뛰지 않는다).
# #2582: --sync-marketplace 는 2b 로 전달 (병합 repo 의 루트 marketplace entry 갱신 + 커밋),
# upstream verify [--plugin <repo>[,..]] = 2b --verify (push · CI run · mirror 버전 읽기 전용 확인).
# #2619: 2b 는 subtree 밖 루트 파일의 upstream 변경도 경고한다 (병합 안 함). upstream port-root
# = 2b --port-root 가 파일별 확인 후 포트하고 (#2621), 포트하지 않을 변경은 upstream root-synced
# [<sha>] = 2b --root-synced 로 확인 지점만 기록한다.
#
# 소비자 / 생산자 (#2604):
#   skills-sync --restore       소비자 — 이 PC 의 전체 활성 계정 설치를 marketplace 에서 채우고 갱신한다. 미러는 건드리지 않는다.
#                               요약 맨 아래에 미러가 밀린 plugin 을 한 줄로 알린다 (읽기 전용).
#   skills-sync upstream sync   생산자 — upstream 이 앞선 plugin 을 모노레포에 병합하고 marketplace drift 를
#                               맞춘다 (= 2b --sync). 로컬 전용 변경이 있는 plugin 은 skip 하고 표시한다.
#                               push 는 --push 를 줄 때만 하고, 그때 CI run 과 미러 버전까지 확인한다.
# Alias: skills-sync (shell-common/aliases/skills_sync.sh)

set -euo pipefail

_SCRIPT_PATH="$(realpath "${BASH_SOURCE[0]}")"
DOTFILES_ROOT="$(cd "$(dirname "$_SCRIPT_PATH")/.." && pwd)"

# shellcheck source=../shell-common/tools/ux_lib/ux_lib.sh
source "${DOTFILES_ROOT}/shell-common/tools/ux_lib/ux_lib.sh"
# shellcheck source=../shell-common/tools/ux_lib/step_runner.sh
source "${DOTFILES_ROOT}/shell-common/tools/ux_lib/step_runner.sh"

# --only 값 = 스텝 이름 (실행 순서). restore-plugins 는 --restore 스텝이다.
US_STEPS="clone pull subtree-pull setup restore-plugins update-plugins restore-check ssot"

_us_help() {
    ux_section "자주 쓰는 작업"
    ux_bullet "skills-sync                        전체 동기화 (clone, pull, 플러그인 갱신, 점검)"
    ux_bullet "skills-sync --restore              이 PC 에 없는 plugin 설치 포함 (전체 활성 계정)"
    ux_bullet "skills-sync upstream               모노레포 plugin 이 upstream 과 얼마나 다른지 확인"
    ux_bullet "skills-sync upstream pull          뒤처진 모든 plugin 병합 (push 는 직접)"
    ux_bullet "skills-sync upstream pull <repo>   그 plugin 만 병합"
    ux_bullet "skills-sync upstream sync --push   미러 갱신 한 번에: 병합, push, CI·미러 버전 확인"
    ux_bullet "skills-sync upstream verify        push 후 CI run 과 사내 mirror 버전 확인 (읽기 전용)"
    ux_usage "skills-sync" "[upstream [pull [<repo>..|--all]|sync [--push]|verify|port-root|root-synced [<sha>]]] [-v|--verbose] [--dry-run] [--restore] [--only <step>] [options]" \
        "clone -> pull -> claude/setup.sh -> update-plugins -> restore --check -> setup-skills-ssot.sh"
    ux_section "동기화"
    ux_bullet "-v, --verbose: stream full sub-script output (SKILLS_SYNC_VERBOSE=1 is the same)"
    ux_bullet "--restore: before update, install missing plugins and enable disabled manifest plugins in every enabled account (CLAUDE_ENABLED_ACCOUNTS; default is read-only drift check only)"
    ux_bullet "--dry-run: preview clone/pull/update/check; with --restore, preview installation too; skip synthesis"
    ux_bullet "--only <step>: run just that one step — ${US_STEPS// /, }"
    ux_bullet "--jobs <N>: repos / marketplaces synced in parallel by pull and update-plugins (default 4, DOTFILES_SKILLS_JOBS)"
    ux_bullet "git-pull-skills options (passed to pull): --all-branches, --target <dir> (see: claude/plugin/git-pull-skills.sh --help)"
    ux_section "upstream (모노레포 plugins/<repo> <- 각 plugin 의 upstream repo, push 는 sync --push 만)"
    ux_bullet "upstream: read-only table vs upstream + next command (exit 1 if a fetch failed; GHES-only repos are not failures)"
    ux_bullet "upstream pull [<repo>.. | --all]: merge those plugins (bare or --all: every plugin whose upstream is ahead); then git push yourself"
    ux_bullet "upstream sync [--push] [--plugin <repo>[,..]]: merge every plugin whose upstream is ahead with --sync-marketplace, skip those with local-only changes (unless --adopt/--keep-local/--force-adopt); --push also pushes, waits for CI (SKILLS_SYNC_VERIFY_TIMEOUT, default 900s) and verifies the mirrors"
    ux_bullet "--adopt: on conflict adopt the upstream tree (lists files, asks unless --yes; default is abort)"
    ux_bullet "--force-adopt: --adopt --yes that also overwrites local-only changes (--yes alone never does)"
    ux_bullet "--plugin-test: after each merge run the plugin's npm test (opt-in; runs upstream code, failure only warns)"
    ux_bullet "--sync-marketplace: fix root marketplace drift of merged plugins in a separate commit (default: warn only)"
    ux_bullet "upstream verify [--plugin <repo>[,..]]: read-only — HEAD pushed, CI run for HEAD, mirror plugin.json version (exit 1 if not green)"
    ux_bullet "upstream port-root [--file <path>].. [--yes]: 모노레포 루트 파일(scripts/, tests/, CLAUDE.md ..) 중 upstream 과 내용이 다른 것을 diff 로 보여주고 파일별 확인 후 로컬 커밋 (--yes: 목록 전부, 로컬 수정도 덮어씀). 남은 파일이 없으면 확인 지점 자동 기록"
    ux_bullet "upstream root-synced [<sha>]: 루트 파일 변경을 <sha>(생략하면 마지막으로 경고한 upstream 커밋)까지 확인했다고 기록 (같은 커밋 재경고 없음)"
    ux_section "고급"
    ux_bullet "--keep-local: on conflict keep the monorepo hunks (= --on-conflict ours)"
    ux_bullet "--upstream-status, --plugin <repo>[,..], --on-conflict abort|upstream|ours, --yes, --all-plugins: the option forms of upstream / upstream pull"
    ux_bullet "SKILLS_SYNC_SUBTREE_PULL=1: full sync also merges every monorepo plugin's upstream after pull (opt-in, never pushes)"
}

# _us_bad_arg <msg> [arg] — usage error before any side effect: exit 2. A
# step-like word (`skills-sync restore --check`) points at --only <step>.
_us_bad_arg() {
    local word="${2:-}" step=""
    ux_error "$1"
    word="${word#"${word%%[!-]*}"}" # leading dashes off: --check reads as check
    case "$word" in
    clone | pull | subtree-pull | setup | ssot | update-plugins | restore-plugins | restore-check) step="$word" ;;
    restore | check) step="restore-check" ;;
    update | plugins) step="update-plugins" ;;
    synthesis | setup-skills-ssot) step="ssot" ;;
    esac
    if [ -n "$step" ]; then
        ux_info "스텝 단독 실행은 --only <step>: skills-sync --only $step"
    fi
    _us_help >&2
    exit 2
}

# Subcommand form (#2573): rewritten into the option form before parsing, so both
# behave the same. A bare "upstream pull" (no <repo>, no --plugin) is --all (#2588).
# -v/--verbose may come before the subcommand; it is put back after the rewrite.
_up_lead=()
while [ "${1:-}" = -v ] || [ "${1:-}" = --verbose ]; do
    _up_lead+=("$1")
    shift
done
if [ "${1:-}" = upstream ]; then
    shift
    if [ "${1:-}" = pull ]; then
        shift
        _up_repos="" _up_all=0 _up_rest=() _up_prev=""
        for arg in "$@"; do
            case "$_up_prev" in --target | --jobs | --only | --plugin | --on-conflict)
                _up_rest+=("$arg")
                _up_prev=""
                continue
                ;;
            esac
            _up_prev="$arg"
            case "$arg" in
            --all) _up_all=1 ;;
            -h | --help | help)
                _us_help
                exit 0
                ;;
            -*) _up_rest+=("$arg") ;;
            # A quoted empty "$repo" must not turn a named pull into --all (an unquoted unset one vanishes before this).
            '') _us_bad_arg "upstream pull: 빈 <repo> 인자" ;;
            *) _up_repos="${_up_repos:+$_up_repos,}$arg" ;;
            esac
        done
        if [ -n "$_up_repos" ] && [ "$_up_all" = 1 ]; then
            _us_bad_arg "upstream pull: <repo> 와 --all 은 함께 쓸 수 없습니다"
        fi
        if [ -z "$_up_repos" ] && [[ " ${_up_rest[*]-} " != *" --plugin"[=\ ]* ]]; then _up_all=1; fi
        if [ "$_up_all" = 1 ]; then _up_rest=(--all-plugins ${_up_rest[@]+"${_up_rest[@]}"}); fi
        set -- --only subtree-pull ${_up_repos:+"--plugin=$_up_repos"} ${_up_rest[@]+"${_up_rest[@]}"}
    else
        case "${1:-}" in
        '' | -*) set -- --upstream-status "$@" ;;
        verify) set -- --upstream-verify "${@:2}" ;;
        sync) set -- --upstream-sync "${@:2}" ;;
        # Root files only (#2619, #2621): the subtree script validates the options.
        port-root) exec "${DOTFILES_ROOT}/claude/plugin/git-subtree-pull-skills.sh" --port-root "${@:2}" ;;
        root-synced) exec "${DOTFILES_ROOT}/claude/plugin/git-subtree-pull-skills.sh" --root-synced "${@:2}" ;;
        *) _us_bad_arg "알 수 없는 upstream 명령: $1 (skills-sync upstream | upstream pull [<repo>..|--all] | upstream sync [--push] | upstream verify | upstream port-root | upstream root-synced [<sha>])" ;;
        esac
    fi
fi

set -- ${_up_lead[@]+"${_up_lead[@]}"} "$@"

verbose="${SKILLS_SYNC_VERBOSE:-0}"
dry_run=0
restore=0
only=""
pull_args=()
subtree_args=()
upstream_status=0
upstream_verify=0
upstream_sync=0
upstream_push=0
prev=""
for arg in "$@"; do
    # A --target value is git-pull-skills' own, even when it reads "-v"/"help".
    if [ "$prev" = --target ]; then
        pull_args+=("$arg")
        prev=""
        continue
    fi
    # --jobs feeds both parallel steps (pull + update-plugins) through the env
    # var they share; each validates the value itself (#2198).
    if [ "$prev" = --jobs ]; then
        export DOTFILES_SKILLS_JOBS="$arg"
        prev=""
        continue
    fi
    if [ "$prev" = --only ]; then
        only="$arg"
        prev=""
        continue
    fi
    if [ "$prev" = --plugin ] || [ "$prev" = --on-conflict ]; then
        subtree_args+=("$prev=$arg")
        prev=""
        continue
    fi
    prev="$arg"
    case "$arg" in
    --jobs | --only | --plugin | --on-conflict) ;;
    --plugin=* | --on-conflict=* | --yes | --plugin-test | --force-adopt | --all-plugins | --sync-marketplace) subtree_args+=("$arg") ;;
    --adopt) subtree_args+=(--on-conflict=upstream) ;;
    --keep-local) subtree_args+=(--on-conflict=ours) ;;
    --upstream-status) upstream_status=1 ;;
    --upstream-verify) upstream_verify=1 ;;
    --upstream-sync) upstream_sync=1 ;;
    --push) upstream_push=1 ;;
    --jobs=*) export DOTFILES_SKILLS_JOBS="${arg#*=}" ;;
    --only=*) only="${arg#*=}" ;;
    -h | --help | help)
        # Before any side effect — summary mode would otherwise swallow
        # git-pull-skills' help text and still run the full sync.
        _us_help
        exit 0
        ;;
    -v | --verbose) verbose=1 ;;
    --restore) restore=1 ;;
    --dry-run)
        dry_run=1
        pull_args+=("$arg")
        ;;
    # Mirrors git-pull-skills.sh's option case (--jobs/-h are handled above);
    # update_skills.bats pins that list. Anything else would only fail inside
    # step 2 after clone already ran, so reject it here.
    --all-branches | --target | --target=*) pull_args+=("$arg") ;;
    *) _us_bad_arg "알 수 없는 인자: $arg" "$arg" ;;
    esac
done
case "$prev" in --only | --jobs | --target | --plugin | --on-conflict) _us_bad_arg "$prev 에 값이 필요합니다" ;; esac
for arg in ${subtree_args[@]+"${subtree_args[@]}"}; do
    case "$arg" in
    --on-conflict=abort | --on-conflict=upstream | --on-conflict=ours) ;;
    --on-conflict=*) _us_bad_arg "--on-conflict 허용값: abort, upstream, ours (입력: ${arg#*=})" ;;
    # Empty, or the next option swallowed as the value: reject before clone/pull.
    --plugin= | --plugin=-*) _us_bad_arg "--plugin 에 repo 이름이 필요합니다" ;;
    esac
done
# The subtree script rejects these too, but only after clone and pull have run.
_us_joined=" ${subtree_args[*]-} "
if [[ $_us_joined == *" --force-adopt "* && $_us_joined == *" --on-conflict=ours "* ]]; then
    _us_bad_arg "--force-adopt 와 --keep-local 은 함께 쓸 수 없습니다"
fi
if [[ $_us_joined == *" --all-plugins "* && $_us_joined == *" --plugin="* ]]; then
    _us_bad_arg "--all-plugins 와 --plugin 은 함께 쓸 수 없습니다"
fi
if [ ${#subtree_args[@]} -gt 0 ] && [ -n "$only" ] && [ "$only" != subtree-pull ]; then
    _us_bad_arg "--plugin/--on-conflict/--adopt/--keep-local/--force-adopt/--yes/--plugin-test/--all-plugins/--sync-marketplace 는 subtree-pull 스텝 옵션입니다 (--only $only 와 함께 쓸 수 없음)"
fi
if [ "$upstream_push" = 1 ] && [ "$upstream_sync" != 1 ]; then
    _us_bad_arg "--push 는 upstream sync 에서만 씁니다: skills-sync upstream sync --push"
fi
# Mirror producer loop (#2604): the subtree script's own report, no sync step runs.
if [ "$upstream_sync" = 1 ]; then
    if [ "$restore" = 1 ] || [ -n "$only" ] || [ "$upstream_status$upstream_verify" != 00 ]; then
        _us_bad_arg "upstream sync 는 --restore, --only, --upstream-status, --upstream-verify 와 함께 쓸 수 없습니다"
    fi
    if [ "$upstream_push" = 1 ]; then subtree_args+=(--push); fi
    exec "${DOTFILES_ROOT}/claude/plugin/git-subtree-pull-skills.sh" --sync \
        ${pull_args[@]+"${pull_args[@]}"} ${subtree_args[@]+"${subtree_args[@]}"}
fi
# Read-only verify after a push (#2582): only --target / --plugin apply.
if [ "$upstream_verify" = 1 ]; then
    for arg in ${subtree_args[@]+"${subtree_args[@]}"}; do
        case "$arg" in --plugin=*) ;; *) _us_bad_arg "upstream verify 는 --plugin, --target 만 받습니다 (입력: $arg)" ;; esac
    done
    exec "${DOTFILES_ROOT}/claude/plugin/git-subtree-pull-skills.sh" --verify \
        ${pull_args[@]+"${pull_args[@]}"} ${subtree_args[@]+"${subtree_args[@]}"}
fi
# Read-only status: the subtree script's own table, no sync step runs (#2561).
if [ "$upstream_status" = 1 ]; then
    exec "${DOTFILES_ROOT}/claude/plugin/git-subtree-pull-skills.sh" --status \
        ${pull_args[@]+"${pull_args[@]}"} ${subtree_args[@]+"${subtree_args[@]}"}
fi
if [ -n "$only" ]; then
    case " $US_STEPS " in
    *" $only "*) ;;
    *) _us_bad_arg "알 수 없는 스텝: $only (--only 허용값: ${US_STEPS// /, })" ;;
    esac
    if [ "$dry_run" = 1 ]; then
        case "$only" in setup | ssot) _us_bad_arg "--dry-run 은 합성 스텝($only)을 실행하지 않습니다" ;; esac
    fi
    if [ "$only" = restore-plugins ]; then restore=1; fi
fi

# Last "◆ <key>: <n>" (or ux_lib-fallback "* <key>: <n>") Summary count in
# $_US_CLEAN (the step output with ANSI escapes stripped, set by _us_digest);
# empty when the line is missing. <key> is an ERE.
# shellcheck disable=SC2317  # reached only via the STEP_*_FN callbacks
_us_count() {
    sed -En "s/^[[:space:]]*(◆|\*) $1: ([0-9]+).*$/\2/p" <<<"$_US_CLEAN" | tail -n 1
}

# Per-item success lines ("✅ <msg>", or ux_lib-fallback "OK: <msg>") in
# $_US_CLEAN: the <msg> part, rewritten by the sed ERE "<pattern>/<replacement>"
# pair(s) in "$@" (each run as s/^<pattern>/<replacement>/p, first match wins:
# `t` ends the cycle so a rewritten line is never re-matched) — the STEP_DETAIL
# source (#2337). No match -> empty. The patterns mirror the sub-scripts'
# ux_success wording; tests/bats/scripts/update_skills.bats pins that wording.
# shellcheck disable=SC2317  # reached only via the STEP_*_FN callbacks
_us_items() {
    local args=() e
    for e in "$@"; do args+=(-e "s/^$e/p" -e t); done
    sed -En 's/^[[:space:]]*(✅|OK:)[[:space:]]+//p' <<<"$_US_CLEAN" | sed -En "${args[@]}"
}

# STEP_DIGEST_FN: change counts from the sub-script's Summary block (F-3),
# plus STEP_DETAIL — one line per updated / cloned item (#2337).
# A missing/changed Summary or per-item format just drops the digest/detail.
# shellcheck disable=SC2317  # reached only via the STEP_*_FN callbacks
_us_digest() {
    local n up en en_label odd merged pending commits
    # Strip SGR (\e[..m) and charset selects (\e(B — part of `tput sgr0` on
    # xterm-like TERMs, which ux_lib emits even when output is redirected).
    _US_CLEAN=$(sed -e 's/\x1b\[[0-9;]*m//g' -e 's/\x1b[()][0-9A-Za-z]//g' "$STEP_OUT")
    case "$1" in
    git-clone-skills*)
        n=$(_us_count Cloned)
        if [ -z "$n" ]; then n=$(_us_count "Would clone"); fi
        if [ -n "$n" ] && [ "$n" != 0 ]; then
            STEP_DIGEST="신규 clone $n"
            # Dry-run ("Would clone") prints no "cloned from" line, so no detail.
            STEP_DETAIL=$(_us_items '([^[:space:]]+): cloned from .*$/\1')
        fi
        ;;
    git-pull-skills*)
        n=$(_us_count Updated)
        if [ -z "$n" ]; then n=$(_us_count "Updates available"); fi
        up=$(_us_count "Up to date")
        if [ -n "$n" ] && [ -n "$up" ]; then
            STEP_DIGEST="갱신 $n / 최신 $up"
            # Unpushed local commits (e.g. a subtree-pull merge) stay visible (#2556).
            pending=$(_us_count "Push pending \\(commits\\)")
            if [ -n "$pending" ] && [ "$pending" != 0 ]; then STEP_DIGEST="$STEP_DIGEST / push 대기 $pending"; fi
            # Detail only under a digest; dry-run ("Updates available") has no
            # "updated via" lines, so it shows the count alone.
            if [ "$n" != 0 ]; then
                STEP_DETAIL=$(_us_items \
                    '([^[:space:]]+): (updated via (ff-only|rebase|merge)|synced and pushed to origin) .*$/\1')
            fi
            # Real run only ("Updated", not dry-run's "Updates available").
            if [ -n "$(_us_count Updated)" ]; then
                _US_PULL_N=$n
                _US_PULLED=$STEP_DETAIL
            fi
        fi
        ;;
    git-subtree-pull-skills*)
        merged=$(_us_count "Upstream merged")
        n=${merged:-$(_us_count "Upstream changes available")}
        up=$(_us_count "Manual pull needed")
        if [ -n "$n" ] && [ "$n" != 0 ]; then
            if [ -n "$merged" ]; then
                commits=$(_us_count "Upstream commits merged")
                STEP_DIGEST="upstream 병합 $n plugin${commits:+ (커밋 $commits)} / push 대기"
                _US_SUBTREE_MERGED=$n
            else
                STEP_DIGEST="upstream 변경 있음 $n"
            fi
            STEP_DETAIL=$(_us_items '([^[:space:]]+): merged upstream .*$/\1')
        fi
        if [ -n "$up" ] && [ "$up" != 0 ]; then STEP_DIGEST="${STEP_DIGEST:+$STEP_DIGEST / }수동 pull 필요 $up"; fi
        # Root marketplace drift fails the monorepo CI after a push (#2582).
        up=$(_us_count "Marketplace drift")
        if [ -n "$up" ] && [ "$up" != 0 ]; then STEP_DIGEST="${STEP_DIGEST:+$STEP_DIGEST / }marketplace 드리프트 $up"; fi
        up=$(_us_count "Marketplace synced")
        if [ -n "$up" ] && [ "$up" != 0 ]; then
            STEP_DIGEST="${STEP_DIGEST:+$STEP_DIGEST / }marketplace sync $up"
            if [ -z "$_US_SUBTREE_MERGED" ]; then
                STEP_DIGEST="$STEP_DIGEST / push 대기"
                _US_SUBTREE_MERGED=$up
            fi
        fi
        # The sub-script's exact push command (monorepo path + branch).
        [ -z "$_US_SUBTREE_MERGED" ] || _US_PUSH_CMD=$(sed -En 's/^.*병합 후:[[:space:]]+(git -C .* push origin [^[:space:]]+).*$/\1/p' <<<"$_US_CLEAN" | tail -n 1)
        # Folders no manifest names are skipped; say so instead of hiding them (#2561).
        up=$(_us_count "Excluded")
        if [ -n "$up" ] && [ "$up" != 0 ]; then
            STEP_DIGEST="${STEP_DIGEST:+$STEP_DIGEST / }제외 $up (marketplaces.json 에 없음 — --plugin, --upstream-status)"
        fi
        ;;
    restore-plugins*)
        # restore.sh's plain (non-TTY) ux_success has no ✅/OK: prefix, so the
        # per-item lines are matched with the prefix optional, not via _us_items.
        n=$(_us_count "Plugins installed")
        up=$(_us_count "Marketplaces added")
        if [ -n "$n" ]; then
            STEP_DIGEST="신규 설치 $n"
            en=$(_us_count Enabled) en_label="활성화"
        else
            n=$(_us_count "Plugins \\(would install\\)")
            up=$(_us_count "Marketplaces \\(would add\\)")
            en=$(_us_count "Enabled \\(would enable\\)") en_label="활성화 예정"
            if [ -n "$n" ]; then STEP_DIGEST="설치 예정 $n"; fi
        fi
        if [ -n "$up" ] && [ "$up" != 0 ]; then STEP_DIGEST="${STEP_DIGEST:+$STEP_DIGEST / }마켓플레이스 $up"; fi
        if [ "${en:-0}" != 0 ]; then STEP_DIGEST="$STEP_DIGEST / $en_label $en"; fi
        if [ "${n:-0}" != 0 ] || [ "${en:-0}" != 0 ]; then
            # A real install/enable needs a new session to load it (dry-run changes nothing).
            case "$STEP_DIGEST" in 신규*) STEP_DIGEST="$STEP_DIGEST (새 Claude Code 세션 시작 필요)" ;; esac
            # " (<account>)" follows the item when several accounts are targeted (#2514).
            STEP_DETAIL=$(sed -En -e 's/^[[:space:]]*(✅|OK:)?[[:space:]]*install: ([^[:space:]]+( \([^)]*\))?)$/\2/p' \
                -e 's/^[[:space:]]*(✅|OK:)?[[:space:]]*enable: ([^[:space:]]+( \([^)]*\))?)$/활성화: \2/p' <<<"$_US_CLEAN")
        fi
        # Skips exit 0 with no WARN: prefix, so name them in the digest.
        if grep -q 'claude CLI 없음' <<<"$_US_CLEAN"; then STEP_DIGEST="claude CLI 없음 — 건너뜀"; fi
        if grep -q '플러그인 저장소 없음' <<<"$_US_CLEAN"; then
            STEP_DIGEST="${STEP_DIGEST:+$STEP_DIGEST / }plugins 저장소 없음 skip (claude/setup.sh 확인)"
        fi
        ;;
    update-plugins*)
        # Failed>0 exits 1, so a digest (rc 0 only) never needs a failure count.
        n=$(_us_count "Plugins updated")
        up=$(_us_count "Plugins up to date")
        if [ -n "$n" ] && [ -n "$up" ]; then
            STEP_DIGEST="갱신 $n / 최신 $up"
            # update-plugins' restart hint is ux_info, so summary mode would hide it.
            if [ "$n" != 0 ]; then
                STEP_DIGEST="$STEP_DIGEST (실행 중인 Claude Code 세션 재시작 필요)"
                STEP_DETAIL=$(_us_items '([^[:space:]]+): updated (.+)$/\1: \2' \
                    '([^[:space:]]+): updated$/\1')
            fi
            _US_PLUG_N=$n
            _US_PLUGGED=$STEP_DETAIL
        else
            n=$(_us_count "Plugins \\(would update\\)")
            if [ -n "$n" ]; then STEP_DIGEST="갱신 예정 $n"; fi
        fi
        for odd in "Plugins with an unrecognized result:미인식" "Plugins skipped \\(not installed\\):미설치 skip" \
            "Marketplaces skipped \\(not registered\\):미등록 skip"; do
            n=$(_us_count "${odd%%:*}")
            if [ -n "$n" ] && [ "$n" != 0 ]; then STEP_DIGEST="${STEP_DIGEST:+$STEP_DIGEST / }${odd#*:} $n"; fi
        done
        ;;
    esac
    return 0
}

# Repo-vs-plugin update sets, filled by _us_digest from the pull / update-plugins
# STEP_DETAIL (repo names; "<plugin>@<marketplace>[: old -> new]" lines).
_US_PULL_N=""
_US_PULLED=""
_US_SUBTREE_MERGED="" # subtree-pull merges awaiting a push (#2573)
_US_PUSH_CMD=""       # their push command, as the sub-script printed it
_US_PLUG_N=""
_US_PLUGGED=""

# _us_mismatch_note — one info line on why "repo 갱신 N" and "플러그인 갱신 M"
# differ: a pulled repo whose marketplace (same name as the repo) got no
# plugin update (no version bump, or not a marketplace), and a plugin updated
# from a marketplace that was not pulled here (external). Silent when they match.
_us_mismatch_note() {
    local mkts r id stale="" extra="" note
    if [ -z "$_US_PULL_N" ] || [ -z "$_US_PLUG_N" ]; then return 0; fi
    mkts=$(sed -E 's/:.*$//; s/^.*@//' <<<"$_US_PLUGGED")
    while IFS= read -r r; do
        if [ -n "$r" ] && ! grep -Fxq -- "$r" <<<"$mkts"; then stale="${stale:+$stale, }$r"; fi
    done <<<"$_US_PULLED"
    while IFS= read -r id; do
        id=${id%%:*}
        if [ -n "$id" ] && ! grep -Fxq -- "${id##*@}" <<<"$_US_PULLED"; then extra="${extra:+$extra, }$id"; fi
    done <<<"$_US_PLUGGED"
    if [ -z "$stale$extra" ]; then return 0; fi
    note="repo 갱신 $_US_PULL_N / 플러그인 갱신 $_US_PLUG_N —"
    if [ -n "$stale" ]; then note="$note pull 됐으나 플러그인 버전 불변: $stale"; fi
    if [ -n "$extra" ]; then note="$note${stale:+ ·} pull 없이 갱신(외부 marketplace): $extra"; fi
    ux_info "$note"
}

# restore.sh's per-item failure report (#2453): "permanent<TAB>item<TAB>fix" /
# "transient<TAB>item" lines, written only while the restore-plugins step runs.
US_RESTORE_REPORT=""

# _us_perm_fixes — unique fix commands of this run's permanent restore failures.
_us_perm_fixes() {
    [ -n "$US_RESTORE_REPORT" ] || return 0
    awk -F'\t' '$1 == "permanent" && !seen[$3]++ { print $3 }' "$US_RESTORE_REPORT" 2>/dev/null || true
}

# _us_retryable_missing <check-output-file> — the "not installed" / "disabled"
# items of a restore --check run that are not permanent restore failures;
# skills-sync --restore is advised only for these (#2453, #2514).
_us_retryable_missing() {
    local perm=""
    if [ -n "$US_RESTORE_REPORT" ]; then
        perm=$(awk -F'\t' '$1 == "permanent" { print $2 }' "$US_RESTORE_REPORT" 2>/dev/null || true)
    fi
    sed -En 's/^WARN: .* (not installed|disabled): ([^[:space:]]+)( \([^)]*\))?$/\2/p' "$1" | grep -Fxv -- "${perm:-@none@}" || true
}

# STEP_HINT_FN: per-step fix hint on failure.
# shellcheck disable=SC2317  # reached only via the STEP_*_FN callbacks
_us_hint() {
    # The plugin sub-scripts all exit 2 on a usage error; then the network /
    # conflict hints below would point the wrong way. step_run sets
    # STEP_LAST_RC before calling this hint.
    if [ "${STEP_LAST_RC:-0}" = 2 ]; then
        case "$1" in
        git-* | restore* | update-plugins*)
            ux_bullet_sub "인자 확인 — skills-sync -h (사용법 오류, exit 2; 스텝 단독 실행은 --only <step>)"
            return 0
            ;;
        esac
    fi
    case "$1" in
    git-clone-skills*) ux_bullet_sub "manifest(claude/plugin/marketplaces.json) 와 네트워크/인증 확인" ;;
    git-subtree-pull-skills*) ux_bullet_sub "모노레포 clone 상태와 git-subtree 설치 확인 — claude/plugin/git-subtree-pull-skills.sh --dry-run" ;;
    git-pull-skills*) ux_bullet_sub "충돌/분기된 repo 확인 — skills-sync --dry-run 으로 대상 미리보기" ;;
    restore-plugins*)
        # A permanent failure never heals on a re-run: show its fix instead (#2453).
        _us_perm_fixes | while IFS= read -r fix; do ux_bullet_sub "영구 실패 조치: $fix"; done
        if [ -z "$(_us_perm_fixes)" ] || grep -q '^transient' "$US_RESTORE_REPORT" 2>/dev/null; then
            ux_bullet_sub "네트워크/인증 확인 후 skills-sync 재실행 — 남은 항목만 다시 설치 (이후 단계는 이미 진행됨)"
        fi
        ;;
    update-plugins*) ux_bullet_sub "네트워크/claude CLI 확인 후 skills-sync 재실행 (6단계는 이미 진행됨)" ;;
    esac
    return 0
}

# Planned steps, in run order — numbered "n/total" in verbose mode, so an
# --only run reads 1/1 instead of borrowing its full-run position.
planned=(clone pull)
# --plugin / --on-conflict / --yes only mean something to subtree-pull: they opt in.
if [ "${SKILLS_SYNC_SUBTREE_PULL:-0}" = 1 ] || [ ${#subtree_args[@]} -gt 0 ]; then planned+=(subtree-pull); fi
if [ "$dry_run" != 1 ]; then planned+=(setup); fi
if [ "$restore" = 1 ]; then planned+=(restore-plugins); fi
planned+=(update-plugins restore-check)
if [ "$dry_run" != 1 ]; then planned+=(ssot); fi
if [ -n "$only" ]; then planned=("$only"); fi
step_total=${#planned[@]}
step_n=0

# _us_want <step> — is <step> in this run's plan?
_us_want() {
    case " ${planned[*]} " in *" $1 "*) return 0 ;; esac
    return 1
}

# _us_step <label> <critical|optional> <cmd...> — verbose mode keeps the
# per-step section header so the streamed output reads as before.
_us_step() {
    step_n=$((step_n + 1))
    if [ "$STEP_VERBOSE" = 1 ]; then ux_section "$step_n/$step_total $1"; fi
    step_run "$@"
}

STEP_NAME=skills-sync
STEP_RERUN=skills-sync
STEP_HINT_FN=_us_hint
STEP_DIGEST_FN=_us_digest
STEP_LOG_ALWAYS=0
step_init skills-sync "$verbose"
if [ "$STEP_VERBOSE" != 1 ]; then
    ux_info "skills-sync (요약 모드 — 전체 출력은 skills-sync -v)"
fi

# _us_company_refresh — bring the private company/ manifest repo (internal PC
# only) up to origin/main before any step reads company/*.json (#2446). State
# and fix command come from lib/company_freshness.sh, shared with
# skills-register. Printed outside the step runner so summary mode shows it;
# returns 1 only when a fetch/pull failed (the sync goes on either way).
_us_company_refresh() {
    local sc="${SHELL_COMMON:-$DOTFILES_ROOT/shell-common}" co="${DOTFILES_ROOT}/claude/plugin/company" out
    # shellcheck source=../shell-common/util/setup_mode_read.sh
    . "$sc/util/setup_mode_read.sh" 2>/dev/null || return 0
    _dotfiles_company_active "${DOTFILES_ROOT}/claude/plugin" || return 0
    # shellcheck source=../shell-common/lib/company_freshness.sh
    if ! . "$sc/lib/company_freshness.sh" 2>/dev/null; then
        ux_warning "company_freshness.sh 를 읽지 못해 company/ 갱신을 건너뜁니다: $sc/lib"
        return 1
    fi
    if ! out=$(git -C "$co" fetch --quiet origin 2>&1); then
        ux_warning "company/ origin fetch 실패 — 낡은 company/*.json 으로 진행합니다"
        if [ -n "$out" ]; then ux_bullet_sub "$out"; fi
        return 1
    fi
    _company_freshness "$co"
    case "$CF_STATE" in
    fresh) return 0 ;;
    behind)
        if [ "$dry_run" = 1 ]; then
            ux_info "--dry-run: $CF_MSG — 실행 시: $CF_FIX"
            return 0
        fi
        local gd
        gd=$(git -C "$co" rev-parse --absolute-git-dir)
        # Never touch a rebase/am the user left running: only abort our own below.
        if [ -d "$gd/rebase-merge" ] || [ -d "$gd/rebase-apply" ]; then
            ux_warning "company/ 에 진행 중인 rebase/am 이 있어 갱신을 건너뜁니다 — 정리 후: $CF_FIX"
            return 1
        fi
        if out=$(git -C "$co" pull --quiet --rebase --autostash origin main 2>&1); then
            # A conflicting autostash re-apply still exits 0; the changes stay in the stash.
            if [ -n "$(git -C "$co" ls-files -u)" ] || grep -qi 'autostash.*conflict' <<<"$out"; then
                ux_warning "company/ 는 갱신했지만 미커밋 변경 재적용이 충돌했습니다 — 변경은 git -C '$co' stash list 에 보존, 충돌 정리 후 다시 실행하세요"
                return 1
            fi
            ux_success "company/ main 을 origin/main 으로 갱신했습니다"
            return 0
        fi
        # A conflicted rebase would leave company/*.json half-merged for later steps.
        git -C "$co" rebase --abort >/dev/null 2>&1 || true
        ux_warning "company/ 갱신 실패 — 낡은 company/*.json 으로 진행합니다 ($CF_FIX)"
        if [ -n "$out" ]; then ux_bullet_sub "$out"; fi
        return 1
        ;;
    *)
        # Never switched automatically: guidance only (#2446).
        ux_warning "$CF_MSG"
        if [ -n "$CF_FIX" ]; then ux_bullet_sub "정리: $CF_FIX"; fi
        return 0
        ;;
    esac
}
company_rc=0
if _us_want restore-plugins || _us_want update-plugins || _us_want restore-check; then
    _us_company_refresh || company_rc=1
fi

# --dry-run: clone/pull/update/check preview; synthesis (3/6) is skipped.
clone_args=()
plugins_args=()
sfx=""
if [ "$dry_run" = 1 ]; then
    clone_args=(--dry-run)
    plugins_args=(--dry-run)
    sfx=" (dry-run)"
fi

if _us_want clone; then
    _us_step "git-clone-skills$sfx" critical \
        "${DOTFILES_ROOT}/claude/plugin/git-clone-skills.sh" ${clone_args[@]+"${clone_args[@]}"}
fi
if _us_want pull; then
    _us_step "git-pull-skills$sfx" critical \
        "${DOTFILES_ROOT}/claude/plugin/git-pull-skills.sh" ${pull_args[@]+"${pull_args[@]}"}
fi
subtree_rc=0
if _us_want subtree-pull; then
    # Optional: a conflict is a per-repo WARN inside; only a broken run fails.
    _us_step "git-subtree-pull-skills$sfx" optional \
        "${DOTFILES_ROOT}/claude/plugin/git-subtree-pull-skills.sh" ${pull_args[@]+"${pull_args[@]}"} \
        ${subtree_args[@]+"${subtree_args[@]}"}
    subtree_rc=$STEP_LAST_RC
    # Summary mode hides the sub-script's own push hint (#2573).
    if [ -n "$_US_SUBTREE_MERGED" ]; then
        ux_info "병합 후: ${_US_PUSH_CMD:-모노레포에서 git push origin main} (push 하지 않으면 사내 mirror 가 갱신되지 않는다) — push 후 확인: skills-sync upstream verify"
    fi
fi
if _us_want setup; then
    _us_step claude/setup.sh critical "${DOTFILES_ROOT}/claude/setup.sh"
fi
# 선택 설치/갱신/점검 실패(네트워크 등)는 합성을 막지 않는다 — 끝까지 진행한
# 뒤 첫 비0 종료 코드로 끝낸다.
final_rc=$subtree_rc
if _us_want restore-plugins; then
    # Every enabled account: the store is shared but enabledPlugins is not (#2514).
    restore_args=(--all-accounts --skip-without-claude)
    [ "$dry_run" = 1 ] && restore_args=(--all-accounts --dry-run)
    US_RESTORE_REPORT=$(mktemp "${TMPDIR:-/tmp}/skills-sync-restore.XXXXXX") || US_RESTORE_REPORT=""
    # shellcheck disable=SC2064  # expand the path now: the trap must remove this file
    if [ -n "$US_RESTORE_REPORT" ]; then trap "rm -f '$US_RESTORE_REPORT'" EXIT; fi
    export RESTORE_FAILURE_REPORT="$US_RESTORE_REPORT"
    _us_step "restore-plugins$sfx" optional \
        "${DOTFILES_ROOT}/claude/plugin/restore.sh" "${restore_args[@]}"
    if [ "$final_rc" = 0 ]; then final_rc=$STEP_LAST_RC; fi
    unset RESTORE_FAILURE_REPORT
fi
if _us_want update-plugins; then
    _us_step "update-plugins$sfx" optional \
        "${DOTFILES_ROOT}/claude/plugin/update-plugins.sh" ${plugins_args[@]+"${plugins_args[@]}"}
    if [ "$final_rc" = 0 ]; then final_rc=$STEP_LAST_RC; fi
fi
# shellcheck disable=SC2317  # reached only via step_run
_us_restore_check() {
    local out rc
    if ! out=$(mktemp "${TMPDIR:-/tmp}/skills-sync-check.XXXXXX"); then
        # No scratch file: stream as before and keep the generic restore hint.
        "${DOTFILES_ROOT}/claude/plugin/restore.sh" --all-accounts --check --skip-without-claude
        rc=$?
        if [ "$rc" -eq 1 ]; then
            ux_warning "누락 항목을 설치하려면 skills-sync --restore 를 실행하세요"
            return 0
        fi
        return "$rc"
    fi
    "${DOTFILES_ROOT}/claude/plugin/restore.sh" --all-accounts --check --skip-without-claude >"$out" 2>&1
    rc=$?
    cat "$out"
    if [ "$rc" -eq 1 ]; then
        # Items that failed permanently this run already got their fix (#2453).
        if [ -n "$(_us_retryable_missing "$out")" ]; then
            ux_warning "누락 항목을 설치하려면 skills-sync --restore 를 실행하세요"
        fi
        rc=0
    fi
    rm -f "$out"
    return "$rc"
}
if _us_want restore-check; then
    # Capture this check even in verbose mode so its drift reaches the summary.
    _us_check_verbose=$STEP_VERBOSE
    _us_check_out=$STEP_OUT
    if [ "$STEP_VERBOSE" = 1 ]; then STEP_OUT=$(mktemp); fi
    STEP_VERBOSE=0
    _us_step "restore --check" optional _us_restore_check
    if [ -n "$(_us_retryable_missing "$STEP_OUT")" ]; then
        ux_warning "누락 항목 설치: skills-sync --restore (비활성 플러그인 활성화 포함)"
    fi
    if [ "$_us_check_verbose" = 1 ]; then
        cat "$STEP_OUT"
        rm -f "$STEP_OUT"
    fi
    STEP_OUT=$_us_check_out
    STEP_VERBOSE=$_us_check_verbose
    if [ "$final_rc" = 0 ]; then final_rc=$STEP_LAST_RC; fi
fi
# _us_unregistered_check — warn about each workspace marketplace repo that no
# manifest names, so Claude Code never installs it (#2443). Printed outside the
# step runner so summary mode shows it too; it never changes the exit code.
_us_unregistered_check() {
    # shellcheck source=../shell-common/lib/skill_sources.sh
    . "${SHELL_COMMON:-$DOTFILES_ROOT/shell-common}/lib/skill_sources.sh" 2>/dev/null || true
    local ws pdir="${DOTFILES_ROOT}/claude/plugin"
    ws="${SKILLS_DIR:-${WORKSPACE_ROOT:-$(_skill_workspace_default 2>/dev/null || printf '%s' "$HOME/para/project/skills")}}"
    local ignore="claude/plugin/skills-workspace-ignore.local.json"
    local known="" f mf name plugins url owner p n=0
    [ -d "$ws" ] && command -v jq >/dev/null 2>&1 || return 0
    # shellcheck source=../shell-common/lib/gh_host.sh
    . "${SHELL_COMMON:-$DOTFILES_ROOT/shell-common}/lib/gh_host.sh" 2>/dev/null || true
    # shellcheck source=../shell-common/lib/claude_plugin_manifest.sh
    . "${SHELL_COMMON:-$DOTFILES_ROOT/shell-common}/lib/claude_plugin_manifest.sh" 2>/dev/null || true
    for f in marketplaces.json marketplaces.local.json company/marketplaces.json \
        company/marketplaces.local.json skills-workspace-ignore.local.json; do
        if [ -r "$pdir/$f" ]; then known+=$(jq -r 'keys[]' "$pdir/$f" 2>/dev/null || true)$'\n'; fi
    done
    local dir mfs=("$ws"/*/.claude-plugin/marketplace.json)
    # Monorepo layout (#2533): repos outside it are cloned beside plugins/.
    case "$ws" in */plugins) mfs+=("${ws%/plugins}"/*/.claude-plugin/marketplace.json) ;; esac
    for mf in "${mfs[@]}"; do
        [ -r "$mf" ] || continue
        name=$(jq -r '.name // empty' "$mf" 2>/dev/null) || name=""
        if [ -z "$name" ] || grep -Fxq -- "$name" <<<"$known"; then continue; fi
        plugins=$(jq -r '[.plugins[]?.name // empty] | join(", ")' "$mf" 2>/dev/null) || plugins=""
        dir="${mf%/.claude-plugin/marketplace.json}"
        url=$(git -C "$dir" remote get-url origin 2>/dev/null) ||
            url="<$name 의 origin URL>"
        # A monorepo member has no .git, so git answers with the monorepo's URL;
        # its marketplace is the split mirror <owner>/<folder>.
        if [ ! -e "$dir/.git" ] && [[ $url == */* ]]; then url="${url%/*}/${dir##*/}"; fi
        # Same .git form skills-register stores, so the printed command is final (#2453).
        if command -v _claude_plugin_git_url >/dev/null 2>&1; then url=$(_claude_plugin_git_url "$url"); fi
        n=$((n + 1))
        # A plugin name another marketplace already ships is a dev fork, not a
        # registration candidate: skills-register would refuse it (#2453).
        owner=""
        if command -v _claude_plugin_name_owner >/dev/null 2>&1; then
            while IFS= read -r p; do
                [ -n "$p" ] || continue
                if owner=$(_claude_plugin_name_owner "$p" "$name" "$pdir/plugins.json" "$pdir/plugins.local.json" \
                    "$pdir/company/plugins.json" "$pdir/company/plugins.local.json"); then break; fi
                owner=""
            done < <(jq -r '.plugins[]?.name // empty' "$mf" 2>/dev/null || true)
        fi
        if [ -n "$owner" ]; then
            ux_warning "미등록 marketplace: $name (plugin: ${plugins:-?}) — $owner 과 이름이 겹칩니다"
            ux_bullet_sub "개발용 fork 라면 제외: $ignore 에 \"$name\" 추가"
            continue
        fi
        ux_warning "미등록 marketplace: $name (plugin: ${plugins:-?}) — Claude Code 에 설치되지 않습니다"
        if command -v _gh_host_is_github_com >/dev/null 2>&1 && _gh_host_is_github_com "$url"; then
            ux_bullet_sub "등록: skills-register $url 수행하세요 (공용 manifest PR 생성)"
        elif [ -d "$pdir/company/.git" ]; then
            ux_bullet_sub "등록: skills-register $url"
        else
            ux_bullet_sub "등록: 사내(company/ 가 있는) PC 에서 skills-register $url"
        fi
        ux_bullet_sub "설치: 등록 PR 병합 후 skills-sync --restore"
    done
    if [ "$n" -gt 0 ]; then
        ux_bullet_sub "의도적 미등록(Agent Factory 카탈로그 등)은 $ignore 에 {\"<marketplace>\": \"<사유>\"} 로 제외"
    fi
    return 0
}
if _us_want restore-check; then
    _us_unregistered_check
fi

if _us_want ssot; then
    _us_step setup-skills-ssot critical "${DOTFILES_ROOT}/scripts/setup-skills-ssot.sh"
elif [ "$dry_run" = 1 ] && [ -z "$only" ]; then
    ux_info "--dry-run: 합성 단계(claude/setup.sh, setup-skills-ssot.sh)를 건너뜁니다"
fi

_us_mismatch_note
# Re-list permanent restore failures at the end: a re-run never fixes them (#2453).
_us_fixes=$(_us_perm_fixes)
if [ -n "$_us_fixes" ]; then
    ux_warning "재실행으로 해결되지 않는 복원 실패 — 아래 조치 후 skills-sync --restore:"
    while IFS= read -r _us_fix; do ux_bullet_sub "$_us_fix"; done <<<"$_us_fixes"
fi
step_summary "skills-sync$sfx"
# _us_mirror_lag — --restore updates the install straight from the marketplaces, so
# "완료" says nothing about the mirror: name the plugins whose upstream is ahead of
# the monorepo (#2604). Read-only and never changes the exit code.
_us_mirror_lag() {
    local out rc=0 names n
    [ ! -t 2 ] || ux_info "미러 지연 확인 중 (upstream fetch)" >&2
    # A short cap: this line is a hint, not worth 60 s per plugin when github.com is down.
    out=$(SKILLS_SYNC_SKIP_ROOT=1 DOTFILES_SKILLS_FETCH_TIMEOUT="${DOTFILES_SKILLS_FETCH_TIMEOUT:-10}" \
        "${DOTFILES_ROOT}/claude/plugin/git-subtree-pull-skills.sh" --status \
        ${pull_args[@]+"${pull_args[@]}"} 2>/dev/null) || rc=$?
    names=$(sed -En 's/^.*upstream 이 앞선 plugin ([0-9]+)개: (.+)$/\1 \2/p' <<<"$out" | tail -n 1)
    if [ -n "$names" ]; then
        n=${names%% *} names=${names#* }
        if [ "$n" -gt 1 ]; then names="${names%%,*} 외 $((n - 1))개"; fi
        ux_info "미러 지연: $names — skills-sync upstream sync 로 갱신"
    elif [[ "$out" == *"push 대기 커밋"* ]]; then
        ux_info "미러 지연: 모노레포에 push 하지 않은 커밋 있음 — skills-sync upstream sync --push 로 갱신"
    elif [ "$rc" != 0 ]; then
        ux_info "미러 지연 확인 불가 — skills-sync upstream 으로 확인"
    fi
}
if [ "$restore" = 1 ] && [ -z "$only" ]; then _us_mirror_lag; fi
if [ "$final_rc" = 0 ]; then final_rc=$company_rc; fi
exit "$final_rc"
