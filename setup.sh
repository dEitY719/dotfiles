#!/bin/bash

# setup.sh: Shell environment setup orchestrator
#
# PURPOSE: Set up all shell configurations (bash, zsh, git)
# WHEN TO RUN: On initial dotfiles installation (REQUIRED)
#
# This script orchestrates the setup of individual shell environments.
# Each sub-script performs specific initialization:
#   - bash/setup.sh: Sets DOTFILES_BASH_DIR, SHELL_COMMON environment variables
#   - zsh/setup.sh: Provides user feedback and guidance
#   - git/setup.sh: Sets up git configuration
#   - claude/setup.sh: Manages Claude Code settings via symlinks
#
# Only what a shell, git and Claude Code need (#2656). Other harnesses and
# convenience tools are ./setup-extras.sh, which this script never calls.
#
# See docs/.ssot/one-click-setup.md for the full step list and idempotency rules
#
# ⚠️  IMPORTANT: Do NOT delete bash/setup.sh, zsh/setup.sh, git/setup.sh, claude/setup.sh, or gh/setup.sh
#     They perform special initialization beyond simple symlink creation

# Output contract (summary mode, default): one line per step; warnings/failures
# get detail + a fix hint. Full sub-script output goes to $STEP_LOG.
# `./setup.sh -v` or DOTFILES_SETUP_VERBOSE=1 streams everything as before.
# DOTFILES_SETUP_CHOICE=1|2|3 answers the environment menu non-interactively.
# Step levels (critical / optional / notice) and the seven phases live in main()
# below (#2343); the runner itself is shell-common/tools/ux_lib/step_runner.sh
# (#2126), the gate steps are shell-common/lib/setup/bootstrap.sh.

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Shared with setup-extras.sh: ux_lib, step runner, hint/digest hooks (#2656).
# shellcheck source=shell-common/lib/setup/entry.sh
source "${DOTFILES_DIR}/shell-common/lib/setup/entry.sh"
STEP_NAME=setup
STEP_RERUN=./setup.sh

# Gate steps: Claude Code, prerequisites, auth/keys, skills, plugins (#2343).
# shellcheck source=shell-common/lib/setup/bootstrap.sh
source "${DOTFILES_DIR}/shell-common/lib/setup/bootstrap.sh"

SETUP_PHASE_TOTAL=7

_setup_phase() {
    ux_step "$1/$SETUP_PHASE_TOTAL" "$2"
}

# Sets SETUP_CHOICE (1|2|3): $DOTFILES_SETUP_CHOICE > prompt (saved mode = Enter default).
_setup_resolve_choice() {
    local saved="" def="" ans
    case "${DOTFILES_SETUP_CHOICE:-}" in
    1 | 2 | 3) SETUP_CHOICE="$DOTFILES_SETUP_CHOICE" && return 0 ;;
    "") ;;
    *) ux_error "DOTFILES_SETUP_CHOICE 는 1|2|3 이어야 합니다 (현재: ${DOTFILES_SETUP_CHOICE})" && return 1 ;;
    esac
    saved=$(_dotfiles_setup_mode)
    case "$saved" in
    public) def=1 ;;
    internal) def=2 ;;
    external) def=3 ;;
    esac
    if [ ! -t 0 ]; then
        [ -n "$def" ] && SETUP_CHOICE="$def" && return 0
        ux_error "비대화형 실행인데 환경을 알 수 없습니다 — DOTFILES_SETUP_CHOICE=1|2|3 을 지정하세요."
        return 1
    fi
    ux_info "환경 선택: 1) Public PC  2) Internal company PC  3) External company PC (VPN)"
    if [ -n "$def" ]; then
        ans=$(ux_input "선택 (1-3, Enter=현재 ${def} 유지):" '^[1-3]?$')
        SETUP_CHOICE="${ans:-$def}"
    else
        SETUP_CHOICE=$(ux_input "선택 (1-3):" '^[1-3]$')
    fi
}

# Mode is passed as an argument, not piped into the menu (#2140). stdin stays
# non-tty as before: in summary mode a tty prompt would block unseen (output
# goes to the log), so the tty-only prompts skip with a warning instead.
_setup_run_shell_common() {
    local mode
    case "$SETUP_CHOICE" in 1) mode=public ;; 2) mode=internal ;; 3) mode=external ;; esac
    ./shell-common/setup.sh --mode "$mode" </dev/null
}

setup_help() {
    ux_usage "./setup.sh" "[-v|--verbose] [-h|--help]" "Converge this PC's dotfiles: symlinks + per-tool setup (idempotent)"
    ux_bullet "-v, --verbose: stream full sub-script output (default: one line per step, log under \$TMPDIR)"
    ux_bullet "DOTFILES_SETUP_VERBOSE=1: same as -v"
    ux_bullet "DOTFILES_SETUP_CHOICE=1|2|3: answer the environment menu (public/internal/external) non-interactively"
    ux_bullet "Required steps only; other harnesses and convenience tools: ./setup-extras.sh"
    ux_bullet "Missing tools, logins and keys do not stop the run: their commands are listed at the end; run them, then ./setup.sh again"
}

main() {
    case "${1:-}" in
    -h | --help)
        setup_help
        return 0
        ;;
    -v | --verbose) SETUP_VERBOSE=1 ;;
    esac

    _setup_enter_root

    step_init dotfiles-setup "$SETUP_VERBOSE"
    if [ "$STEP_VERBOSE" != 1 ]; then
        ux_info "dotfiles setup (요약 모드 — 전체 출력은 ./setup.sh -v)"
    fi

    _setup_phase 1 "모드 선택, 네트워크 설정"
    # Verbose without DOTFILES_SETUP_CHOICE keeps the original interactive menu
    # (and shell-common's tty-only account ID / account e-mail prompts).
    local sc_step=(_setup_run_shell_common) sc_label="shell-common"
    if [ "$STEP_VERBOSE" = 1 ] && [ -z "${DOTFILES_SETUP_CHOICE:-}" ]; then
        sc_step=(./shell-common/setup.sh)
    else
        _setup_resolve_choice || exit 1
        case "$SETUP_CHOICE" in 1) sc_label+=" (public)" ;; 2) sc_label+=" (internal)" ;; 3) sc_label+=" (external)" ;; esac
    fi
    # Writes proxy.local.sh / security.local.sh, so it stays ahead of every
    # download below. What the steps past here install depends on the saved mode.
    step_run "$sc_label" critical "${sc_step[@]}"
    _setup_resolve_mode

    _setup_phase 2 "Claude Code 설치"
    step_run "Claude Code" notice _setup_ensure_claude
    _setup_claude_next_steps

    _setup_phase 3 "사전 조건 확인"
    _setup_install_apt_prereqs # not a step_run: sudo must be able to prompt (#2652)
    step_run "사전 조건" notice _setup_prereq_check

    _setup_phase 4 "인증과 키 확인"
    step_run "인증과 키" notice _setup_auth_check

    _setup_phase 5 "설정 단계"
    # bats submodules so a fresh clone's ./tests/test doesn't skip bats (#1398).
    # shellcheck source=shell-common/lib/dotfiles_bats_submodules.sh
    source "${DOTFILES_DIR}/shell-common/lib/dotfiles_bats_submodules.sh"
    step_run "bats submodule" optional dotfiles_ensure_bats_submodules "$DOTFILES_DIR"
    step_run bash critical ./bash/setup.sh
    step_run zsh critical bash ./zsh/setup.sh # its #!/bin/zsh may not exist yet (#2652)
    # git/setup.sh creates a missing key; compared here because -v captures no output (#2701).
    if [ ! -f "$HOME/.ssh/id_ed25519" ]; then SETUP_NEW_SSH_KEY=1; fi
    step_run git critical ./git/setup.sh
    if [ ! -f "$HOME/.ssh/id_ed25519" ]; then SETUP_NEW_SSH_KEY=0; fi
    # symlinks.conf SSOT (#2139); before claude, which runs herdr where it is installed (#1855).
    step_run symlinks optional ./shell-common/tools/custom/symlink-manager.sh init
    step_run claude critical _setup_run_claude ./claude/setup.sh
    step_run ssh optional ./ssh/setup.sh
    step_run gh optional ./gh/setup.sh

    _setup_phase 6 "스킬 clone, 플러그인 복원"
    step_run skills-clone notice _setup_clone_skills
    step_run plugins notice _setup_restore_plugins

    _setup_phase 7 "검증과 요약"
    # Post-setup integrity check (#594): JSON parse + NBSP/BOM/NUL scan.
    step_run verify-config critical ./scripts/verify-config-files.sh

    step_summary setup
    _setup_missing_notice
    _setup_next_steps
    _setup_claude_skip_notice
    _setup_omz_notice
    ux_info "다른 harness 와 편의 도구(선택): ./setup-extras.sh"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -e
    main "$@"
fi
