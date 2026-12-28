#!/usr/bin/env bats
# tests/bats/setup/bootstrap_claude.bats
# Root ./bootstrap-claude.sh with sudo, git, the installer and claude stubbed.
# PATH is only $BIN, so the host's git and claude cannot leak in.

load '../test_helper'

setup() {
    setup_isolated_home
    BIN="$HOME/bin"
    mkdir -p "$BIN" "$HOME/dotfiles/shell-common/tools/custom" \
        "$HOME/dotfiles/shell-common/util"
    cp "$_BATS_REAL_DOTFILES_ROOT/shell-common/util/setup_mode_read.sh" "$HOME/dotfiles/shell-common/util/"
    local tool
    for tool in mkdir chmod tr; do
        ln -s "$(command -v "$tool")" "$BIN/$tool"
    done
    printf '#!/bin/sh\nexit 1\n' >"$BIN/curl"
    # apt-get install "installs" a git whose clone only creates .git.
    cat >"$BIN/sudo" <<'STUB'
#!/bin/sh
echo "sudo $*"
[ "$2" = install ] || exit 0
printf '#!/bin/sh\necho "git $*"\nmkdir -p "$3/.git" "$3/shell-common"\n' >"$HOME/bin/git"
chmod +x "$HOME/bin/git"
STUB
    cat >"$HOME/dotfiles/shell-common/tools/custom/install_claude.sh" <<'STUB'
#!/bin/sh
echo "install $*"
mkdir -p "$HOME/.local/bin"
printf '#!/bin/sh\necho "claude in $CLAUDE_CONFIG_DIR"\n' >"$HOME/.local/bin/claude"
chmod +x "$HOME/.local/bin/claude"
STUB
    chmod +x "$BIN/curl" "$BIN/sudo" "$HOME/dotfiles/shell-common/tools/custom/install_claude.sh"
}

teardown() {
    teardown_isolated_home
}

bootstrap() {
    run env PATH="$BIN" /bin/bash "$_BATS_REAL_DOTFILES_ROOT/bootstrap-claude.sh"
}

@test "without curl: prints the apt command and stops" {
    rm "$BIN/curl"
    bootstrap
    assert_failure
    assert_output --partial "sudo apt update && sudo apt install -y curl"
    refute_output --partial "install --yes"
}

@test "internal setup mode (also legacy 2): stops before installing claude" {
    local mode
    for mode in internal 2; do
        echo "$mode" >"$HOME/.dotfiles-setup-mode"
        bootstrap
        assert_failure
        refute_output --partial "install --yes"
    done
}

@test "installs git, clones and installs claude once, then starts it in the bootstrap config dir" {
    bootstrap
    assert_success
    assert_output --partial "sudo apt-get install -y git ca-certificates"
    assert_output --partial "git clone https://github.com/dEitY719/dotfiles.git $HOME/dotfiles"
    assert_output --partial "install --yes"
    assert_output --partial "claude in $HOME/.claude-bootstrap"

    bootstrap
    assert_success
    refute_output --partial "git clone"
    refute_output --partial "install --yes"
}

@test "incomplete checkout: says what to remove and stops" {
    mkdir -p "$HOME/dotfiles/.git"
    rm "$HOME/dotfiles/shell-common/tools/custom/install_claude.sh"
    bootstrap
    assert_failure
    assert_output --partial "checkout 이 불완전합니다"
}

@test "a Windows claude under /mnt does not skip the install" {
    command() {
        if [ "$*" = "-v claude" ] && [ ! -x "$HOME/.local/bin/claude" ]; then
            echo /mnt/c/npm/claude
        else
            builtin command "$@"
        fi
    }
    export -f command
    bootstrap
    unset -f command
    assert_success
    assert_output --partial "install --yes"
}
