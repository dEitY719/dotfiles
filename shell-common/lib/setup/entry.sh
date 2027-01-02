#!/bin/sh
# shellcheck shell=bash
# shellcheck disable=SC2034  # STEP_* / SETUP_VERBOSE are read by the runner and the two mains
# shell-common/lib/setup/entry.sh — what root ./setup.sh and ./setup-extras.sh
# share (#2656): ux_lib and step runner loading, the main-worktree switch, the
# run-local PATH, the network environment, and the per-step hint/digest hooks.
# bash only, explicit source only. The caller sets $DOTFILES_DIR first, and
# STEP_NAME / STEP_RERUN after sourcing.

UX_LIB_SCRIPT="${DOTFILES_DIR}/shell-common/tools/ux_lib/ux_lib.sh"
if [ -f "${UX_LIB_SCRIPT}" ]; then
    # shellcheck source=/dev/null
    source "${UX_LIB_SCRIPT}"
else
    echo "CRITICAL ERROR: UX library script not found at ${UX_LIB_SCRIPT}. Exiting." >&2
    exit 1
fi

SETUP_VERBOSE="${DOTFILES_SETUP_VERBOSE:-0}"

# Shared summary-mode runner: step_init / step_run / step_summary (#2126).
# shellcheck source=shell-common/tools/ux_lib/step_runner.sh
source "${DOTFILES_DIR}/shell-common/tools/ux_lib/step_runner.sh"
STEP_HINT_FN=_step_hint
STEP_DIGEST_FN=_step_digest

# shellcheck source=shell-common/util/setup_mode_read.sh
source "${DOTFILES_DIR}/shell-common/util/setup_mode_read.sh"

# ~/.local/bin and the mise shims stay on PATH for this run only: a tool mise
# installed must not read as missing just because no shell rc activated it yet.
_setup_extend_path() {
    local dir shims="${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}/shims"
    for dir in "$HOME/.local/bin" "$shims"; do
        case ":$PATH:" in *":$dir:"*) continue ;; esac
        if [ -d "$dir" ]; then PATH="$PATH:$dir"; fi
    done
    export PATH
}

# Run a command with the proxy and CA settings ./setup.sh wrote (#2664).
# Subshell: later steps keep the environment they always ran with. security.sh
# also points SSH_AUTH_SOCK at a socket that may not exist, so keep the caller's.
_setup_with_network() {
    (
        sock="${SSH_AUTH_SOCK-}"
        # shellcheck disable=SC2030  # subshell-local on purpose (see above)
        export SHELL_COMMON="${DOTFILES_DIR}/shell-common" DOTFILES_FORCE_INIT=1
        # shellcheck source=shell-common/env/proxy.sh
        . "${SHELL_COMMON}/env/proxy.sh" || true
        # shellcheck source=shell-common/env/security.sh
        . "${SHELL_COMMON}/env/security.sh" || true
        unset DOTFILES_FORCE_INIT
        export SSH_AUTH_SOCK="$sock"
        if [ -z "$sock" ]; then unset SSH_AUTH_SOCK; fi
        "$@"
    ) </dev/null
}

_step_hint() {
    # A critical failure skips _setup_next_steps and the re-run finds the key, so
    # this is the last chance to say what a new SSH key still needs (#2701).
    case "$1" in
    git | claude | verify-config)
        if [ "${SETUP_NEW_SSH_KEY:-0}" = 1 ] && [ -f "$HOME/.ssh/id_ed25519" ]; then
            ux_bullet_sub "새 SSH 키: 백업 복원은 senv ssh restore (age 키 설치 뒤), 백업이 없으면 $HOME/.ssh/id_ed25519.pub 내용을 GitHub Settings > SSH and GPG keys 에 등록"
        fi
        ;;
    esac
    # Same for what the gates left missing (#2736). setup-extras.sh has no gates.
    case "$1" in
    bash | zsh | git | claude | verify-config)
        if declare -F _setup_missing_notice >/dev/null; then _setup_missing_notice; fi
        ;;
    esac
    case "$1" in
    shell-common*) ux_bullet_sub "sudo(APT) 단계 확인 — 단독 재현: ./shell-common/setup.sh --mode <public|internal|external>" ;;
    "bats submodule") ux_bullet_sub "git submodule update --init --recursive tests/bats/lib" ;;
    verify-config) ux_bullet_sub "로그에 표시된 손상 파일(JSON/NBSP/BOM/NUL)을 고친 뒤 재실행" ;;
    "Claude Code") _setup_hint_claude ;;
    "사전 조건" | plugins)
        local fix
        for fix in "${SETUP_FIXES[@]}"; do ux_bullet_sub "$fix"; done
        ;;
    skills-clone) ux_bullet_sub "다시 실행: ./claude/plugin/git-clone-skills.sh" ;;
    esac
}

# Things worth one line that are not warnings (#2343 F-9): the sub-script prints
# them as info, which summary mode would leave in the log only.
_step_digest() {
    case "$1" in
    git) STEP_DIGEST=$(sed -n 's/^.*\(새 SSH 키: .*\) — .*$/\1/p' "$STEP_OUT") ;; # commands: _setup_next_steps
    shell-common*) # external PC notices are info, not warnings (#2665)
        STEP_DETAIL=$(sed -n -e 's/^.*\(Claude account e-mails not set.*\)$/\1/p' \
            -e 's/^.*\(env\/[^ ]* still has placeholder values.*\)$/\1/p' "$STEP_OUT")
        ;;
    vscode-settings)
        STEP_DIGEST=$(sed -n -e 's/^.*\(VS Code 설정 디렉토리가 없어 건너뜁니다\).*$/\1/p' \
            -e 's/^.*\(WSL 에서 cmd\.exe 를 실행할 수 없습니다\).*$/\1 — 건너뜁니다/p' "$STEP_OUT")
        ;;
    avatar-watched-repos) STEP_DIGEST=$(sed -n 's/^.*not on this PC (skipped): /이 PC 에 없는 저장소: /p' "$STEP_OUT") ;;
    herdr) STEP_DIGEST=$(sed -n 's/^.*herdr not on PATH.*$/herdr 바이너리 없음 — herdr-install 실행/p' "$STEP_OUT") ;; # #2728
    hermes)
        STEP_DIGEST=$(sed -n 's/^.*\(Hermes initial setup is not done.*\)$/\1/p' "$STEP_OUT")
        STEP_DETAIL=$(sed -n 's/^.*\(It offers to import Claude Code settings.*\)$/\1/p' "$STEP_OUT")
        ;;
    esac
}

# Canonicalize to the main worktree (issue #589) and cd there. Running a root
# setup script from a linked worktree would otherwise bake the worktree path into every
# ~/.claude-*/{settings.json, statusline-command.sh, skills, docs, ...}
# symlink. When the worktree is later removed those symlinks dangle and
# Claude Code silently reverts to defaults (no statusline, no hooks).
_setup_enter_root() {
    local canonical=""
    if [ -r "${DOTFILES_DIR}/shell-common/lib/dotfiles_root.sh" ]; then
        # shellcheck source=shell-common/lib/dotfiles_root.sh
        source "${DOTFILES_DIR}/shell-common/lib/dotfiles_root.sh"
        canonical=$(_resolve_dotfiles_root_canonical "$DOTFILES_DIR")
        if [ -n "$canonical" ] && [ "$canonical" != "$DOTFILES_DIR" ]; then
            ux_info "워크트리에서 실행됨 — 메인 워크트리로 전환: $canonical"
            DOTFILES_DIR="$canonical"
        fi
    fi
    cd "$DOTFILES_DIR" || exit 1
}
