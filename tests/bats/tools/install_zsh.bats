#!/usr/bin/env bats
# tests/bats/tools/install_zsh.bats
# Issue #2676 — install_zsh.sh decides "oh-my-zsh is installed" by
# oh-my-zsh.sh, and never creates ~/.oh-my-zsh for plugins alone.

load '../test_helper'

setup() {
    setup_isolated_home
    STUB_BIN="$BATS_TEST_TMPDIR/bin"
    export CALL_LOG="$BATS_TEST_TMPDIR/calls"
    mkdir -p "$STUB_BIN"
    : >"$CALL_LOG"
    # sudo and curl are stubbed so a wrong answer can never reach apt or the network.
    local cmd
    for cmd in git sudo curl zsh clear; do
        printf '#!/bin/sh\necho "%s $*" >>"$CALL_LOG"\n' "$cmd" >"$STUB_BIN/$cmd"
        chmod +x "$STUB_BIN/$cmd"
    done
}

teardown() {
    teardown_isolated_home
}

# Run the installer with one answer per prompt.
_install_zsh() {
    PATH="$STUB_BIN:$PATH" run bash "$SHELL_COMMON/tools/custom/install_zsh.sh" \
        < <(printf '%s\n' "$@")
}

@test "AC-1: ~/.oh-my-zsh without oh-my-zsh.sh prints the mv command and fails" {
    mkdir -p "$HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
    _install_zsh y n n y # proceed, no zsh upgrade, then the old script's prompts
    assert_failure
    refute_output --partial "oh-my-zsh is already installed"
    assert_output --partial "mv \"$HOME/.oh-my-zsh\" \"$HOME/.oh-my-zsh.bak\""
    assert_output --partial "back from $HOME/.oh-my-zsh.bak/custom"
    # Never moved or removed for the user: custom/ may hold their files.
    [ -d "$HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions" ]
    run cat "$CALL_LOG"
    refute_output --partial "git "
}

@test "an existing .oh-my-zsh.bak is not offered as the mv target" {
    mkdir -p "$HOME/.oh-my-zsh" "$HOME/.oh-my-zsh.bak"
    _install_zsh y n
    assert_failure
    assert_output --partial "mv \"$HOME/.oh-my-zsh\" \"$HOME/.oh-my-zsh.bak."
}

@test "AC-2: declining oh-my-zsh clones no plugin and creates no ~/.oh-my-zsh" {
    _install_zsh y n n y # proceed, no zsh upgrade, no oh-my-zsh, plugins
    assert_success
    assert_output --partial "Skipping plugin installation"
    [ ! -e "$HOME/.oh-my-zsh" ]
    run cat "$CALL_LOG"
    refute_output --partial "git "
}

@test "an installed oh-my-zsh still gets its plugins" {
    mkdir -p "$HOME/.oh-my-zsh"
    : >"$HOME/.oh-my-zsh/oh-my-zsh.sh"
    _install_zsh y n n y # proceed, no zsh upgrade, no omz update, plugins
    assert_success
    assert_output --partial "oh-my-zsh is already installed"
    # #2703 AC-3: ~/.zshrc is a tracked symlink and loads the plugins by itself.
    assert_output --partial "exec zsh"
    refute_output --partial "plugins=("
    run cat "$CALL_LOG"
    assert_output --partial "git clone https://github.com/zsh-users/zsh-autosuggestions"
    assert_output --partial "git clone https://github.com/zsh-users/zsh-syntax-highlighting"
}

@test "a fresh oh-my-zsh install goes on to the plugins" {
    # The downloaded installer only creates oh-my-zsh.sh; $4 is curl's -o file.
    cat >"$STUB_BIN/curl" <<'EOF'
#!/bin/sh
echo 'mkdir -p "$HOME/.oh-my-zsh" && : >"$HOME/.oh-my-zsh/oh-my-zsh.sh"' >"$4"
EOF
    _install_zsh y n y y # proceed, no zsh upgrade, oh-my-zsh, plugins
    assert_success
    assert_output --partial "oh-my-zsh installed successfully"
    run cat "$CALL_LOG"
    assert_output --partial "zsh-autosuggestions $HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
}

@test "an exported ZSH_CUSTOM receives the plugins" {
    mkdir -p "$HOME/.oh-my-zsh"
    : >"$HOME/.oh-my-zsh/oh-my-zsh.sh"
    export ZSH_CUSTOM="$HOME/my-custom"
    _install_zsh y n n y # proceed, no zsh upgrade, no omz update, plugins
    assert_success
    run cat "$CALL_LOG"
    assert_output --partial "zsh-autosuggestions $HOME/my-custom/plugins/zsh-autosuggestions"
    assert_output --partial "zsh-syntax-highlighting $HOME/my-custom/plugins/zsh-syntax-highlighting"
}
