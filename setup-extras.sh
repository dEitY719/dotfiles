#!/bin/bash

# setup-extras.sh: optional half of the setup — other harnesses and convenience
# tools (#2656). Run it after ./setup.sh, only on PCs that want them.
#
# No gate steps and no environment menu: it reads the mode ./setup.sh saved.
# Same runner, output contract and idempotency rules as setup.sh; a module
# setup.sh is registered in exactly one of the two (scripts/lint_setup_steps.sh).
# See docs/.ssot/one-click-setup.md.

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=shell-common/lib/setup/entry.sh
source "${DOTFILES_DIR}/shell-common/lib/setup/entry.sh"
STEP_NAME=setup-extras
STEP_RERUN=./setup-extras.sh

setup_extras_help() {
    ux_usage "./setup-extras.sh" "[-v|--verbose] [-h|--help]" "Install the optional harnesses and convenience tools (idempotent, run after ./setup.sh)"
    ux_bullet "-v, --verbose: stream full sub-script output (default: one line per step, log under \$TMPDIR)"
    ux_bullet "DOTFILES_SETUP_VERBOSE=1: same as -v"
    ux_bullet "Uses the environment mode ./setup.sh saved; stops without running a step when there is none"
}

main() {
    local mode
    case "${1:-}" in
    -h | --help)
        setup_extras_help
        return 0
        ;;
    -v | --verbose) SETUP_VERBOSE=1 ;;
    esac

    mode=$(_dotfiles_setup_mode)
    case "$mode" in
    public | internal | external) ;;
    *)
        ux_error "저장된 setup mode 가 없습니다 — 먼저 ./setup.sh 를 실행하세요."
        exit 1
        ;;
    esac

    _setup_enter_root
    _setup_extend_path # uv, mise, hermes, ... in a shell not reloaded since ./setup.sh

    step_init dotfiles-setup-extras "$SETUP_VERBOSE"
    if [ "$STEP_VERBOSE" != 1 ]; then
        ux_info "dotfiles setup-extras ($mode, 요약 모드 — 전체 출력은 ./setup-extras.sh -v)"
    fi

    step_run obsidian optional ./obsidian/setup.sh # Obsidian CLI wrapper (#1023)
    step_run herdr optional ./herdr/setup.sh
    step_run hermes optional _setup_with_network ./hermes/setup.sh # 1회 복사 (#1373), CA 적용 (#2664)
    step_run pyenv optional _setup_with_network ./pyenv/setup.sh   # pyenv 만, Python 은 install-py
    step_run agy optional ./agy/setup.sh                           # Antigravity CLI 확인 (#1180)
    step_run node optional _setup_with_network ./node/setup.sh     # mise node@lts, node 없을 때만 (#2747)
    # windows 는 VS Code 를 설치하므로 vscode-settings 보다 앞에 둔다.
    step_run windows optional _setup_with_network ./windows/setup.sh # WSL only, Nerd Font·VS Code 설치
    step_run vscode-extensions optional ./vscode-extensions/setup.sh
    # .vscode/base.json → live VS Code settings (#586); a no-op without VS Code.
    step_run vscode-settings optional ./.vscode/sync-push.sh
    step_run global-packages optional ./global-packages/setup.sh # global uv tools 동기화, 삭제 안 함
    step_run apt-packages optional ./apt/setup.sh                # apt/packages.txt 수렴, 삭제 안 함 (#2558)
    step_run mcporter optional ./mcporter/setup.sh               # exa 키를 .enc.env placeholder 로 (#2106)
    step_run skills-ssot critical ./scripts/setup-skills-ssot.sh
    # Tracked watch list -> ~/.avatars/issue-watcher/watched-repos.json (#2285).
    step_run avatar-watched-repos optional ./shell-common/tools/custom/avatar_watched_repos.sh
    # Post-setup integrity check (#594): JSON parse + NBSP/BOM/NUL scan.
    step_run verify-config critical ./scripts/verify-config-files.sh

    step_summary setup-extras
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -e
    main "$@"
fi
