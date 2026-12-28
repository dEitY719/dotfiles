#!/usr/bin/env bats
# tests/bats/setup/bootstrap_claude.bats
# Root ./bootstrap-claude.sh with sudo, git clone, the installer and claude stubbed.

load '../test_helper'

setup() {
    setup_isolated_home
    BIN="$HOME/bin"
    mkdir -p "$BIN" "$HOME/dotfiles/.git" "$HOME/dotfiles/shell-common/tools/custom"
    printf '#!/bin/sh\nexit 1\n' >"$BIN/sudo"
    cp "$BIN/sudo" "$BIN/git"
    cat >"$HOME/dotfiles/shell-common/tools/custom/install_claude.sh" <<'STUB'
#!/bin/sh
echo "install $*"
mkdir -p "$HOME/.local/bin"
printf '#!/bin/sh\necho "claude in $CLAUDE_CONFIG_DIR"\n' >"$HOME/.local/bin/claude"
chmod +x "$HOME/.local/bin/claude"
STUB
    chmod +x "$BIN"/* "$HOME/dotfiles/shell-common/tools/custom/install_claude.sh"
}

teardown() {
    teardown_isolated_home
}

@test "without curl: prints the apt command and stops" {
    run env PATH="$BIN" /bin/bash "$_BATS_REAL_DOTFILES_ROOT/bootstrap-claude.sh"
    assert_failure
    assert_output --partial "sudo apt update && sudo apt install -y curl"
    refute_output --partial "install --yes"
}

@test "installs claude once, then starts it in the bootstrap config dir" {
    run env PATH="$BIN:/usr/bin:/bin" bash "$_BATS_REAL_DOTFILES_ROOT/bootstrap-claude.sh"
    assert_success
    assert_output --partial "install --yes"
    assert_output --partial "claude in $HOME/.claude-bootstrap"

    run env PATH="$BIN:/usr/bin:/bin" bash "$_BATS_REAL_DOTFILES_ROOT/bootstrap-claude.sh"
    assert_success
    refute_output --partial "install --yes"
}
