#!/bin/bash
# bootstrap-claude.sh: one-line Claude Code install for a fresh WSL, before ./setup.sh
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/dEitY719/dotfiles/main/bootstrap-claude.sh)"
# Plain echo: ux_lib does not exist until the clone. Safe to re-run.
# Not for internal company PCs (they do not use the claude.ai installer).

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

    export PATH="$HOME/.local/bin:$PATH"
    command -v claude >/dev/null || "$repo/shell-common/tools/custom/install_claude.sh" --yes

    echo "Next: run 'cd ~/dotfiles && ./setup.sh' in another terminal."
    # A separate config dir: a login in ~/.claude makes claude/setup.sh skip itself.
    cd "$repo"
    CLAUDE_CONFIG_DIR="$HOME/.claude-bootstrap" claude
}

main "$@"
