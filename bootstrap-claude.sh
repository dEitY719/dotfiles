#!/bin/bash
# bootstrap-claude.sh: one-line Claude Code install for a fresh WSL, before ./setup.sh
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/dEitY719/dotfiles/main/bootstrap-claude.sh)"
# Plain echo: ux_lib does not exist until the clone. Safe to re-run.
# Not for internal company PCs (they do not use the claude.ai installer). The
# guard below only catches re-runs: a fresh PC has no setup-mode file yet.

# main() so a truncated download runs nothing.
main() {
    set -e
    local repo="$HOME/dotfiles"

    if ! command -v curl >/dev/null; then
        echo "curl 이 없습니다. 먼저 실행하세요: sudo apt update && sudo apt install -y curl" >&2
        exit 1
    fi

    if ! command -v git >/dev/null; then
        sudo apt-get update
        sudo apt-get install -y git ca-certificates
    fi

    [ -d "$repo/.git" ] || git clone https://github.com/dEitY719/dotfiles.git "$repo"

    if [ ! -f "$repo/shell-common/tools/custom/install_claude.sh" ]; then
        echo "$repo 의 checkout 이 불완전합니다. $repo 를 지우고 다시 실행하세요." >&2
        exit 1
    fi

    # After the clone: setup_mode_read.sh is the only reader of the mode file.
    . "$repo/shell-common/util/setup_mode_read.sh"
    if [ "$(_dotfiles_setup_mode)" = internal ]; then
        echo "internal PC 에서는 쓰지 않습니다. 사내 절차로 Claude Code 를 설치하세요." >&2
        exit 1
    fi

    export PATH="$HOME/.local/bin:$PATH"
    # WSL appends the Windows PATH: a Windows npm claude under /mnt does not count.
    case "$(command -v claude)" in
        "" | /mnt/*) "$repo/shell-common/tools/custom/install_claude.sh" --yes ;;
    esac

    echo "Next: run 'cd ~/dotfiles && ./setup.sh' in another terminal."
    # A separate config dir: a login in ~/.claude makes claude/setup.sh skip itself.
    cd "$repo"
    CLAUDE_CONFIG_DIR="$HOME/.claude-bootstrap" claude
}

main "$@"
