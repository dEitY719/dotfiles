#!/usr/bin/env bats
# tests/bats/setup/zsh_setup.bats
# Issue #2142 — zsh/setup.sh idempotency via run_module_setup (2 runs, 2nd
# run touches nothing under $HOME). Needs a zsh binary (the script's shebang).

load '../test_helper'

teardown() {
    teardown_isolated_home
}

@test "zsh: idempotent, links ~/.zshrc and seeds ~/.zshrc.local" {
    [ -x /bin/zsh ] || skip "/bin/zsh not installed (script shebang)"
    run_module_setup zsh
    [ "$(readlink "$HOME/.zshrc")" = "${_BATS_REAL_DOTFILES_ROOT}/zsh/zshrc" ]
    [ -f "$HOME/.zshrc.local" ]
}

_home_with_zshrc() { # an isolated $HOME whose .zshrc is this checkout's
    command -v zsh >/dev/null || skip "zsh not installed"
    setup_isolated_home
    ln -s "$_BATS_REAL_DOTFILES_ROOT" "$HOME/dotfiles"
    ln -s "$_BATS_REAL_DOTFILES_ROOT/zsh/zshrc" "$HOME/.zshrc"
}

@test "#2674 AC-2: zshrc without oh-my-zsh starts without a missing-file error" {
    _home_with_zshrc
    run zsh -ic true
    assert_success
    refute_output --partial "no such file"
}

@test "#2674: zshrc still loads oh-my-zsh when it is installed" {
    _home_with_zshrc
    mkdir "$HOME/.oh-my-zsh"
    echo 'echo omz-loaded' >"$HOME/.oh-my-zsh/oh-my-zsh.sh"
    run zsh -ic true
    assert_success
    assert_output --partial "omz-loaded"
}

@test "#2674: a leftover zsh-autosuggestions folder without oh-my-zsh is not listed as a plugin" {
    _home_with_zshrc
    mkdir -p "$HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
    run zsh -ic 'echo "plugins=[$plugins]"'
    assert_success
    assert_output --partial "plugins=[git]"
}

@test "#2703 AC-1: an installed zsh-syntax-highlighting is the last plugin" {
    _home_with_zshrc
    mkdir -p "$HOME/.oh-my-zsh/custom/plugins/"{zsh-autosuggestions,zsh-syntax-highlighting}
    : >"$HOME/.oh-my-zsh/oh-my-zsh.sh"
    run zsh -ic 'echo "plugins=[$plugins]"'
    assert_success
    assert_output --partial "plugins=[git zsh-autosuggestions zsh-syntax-highlighting]"
}

@test "#2703 AC-2: a missing zsh-syntax-highlighting is not listed and gives no error" {
    _home_with_zshrc
    mkdir -p "$HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
    : >"$HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions/zsh-autosuggestions.plugin.zsh"
    # Load each listed plugin like oh-my-zsh does, so a listed but missing one prints an error.
    # shellcheck disable=SC2016
    echo 'for p in ${plugins:#git}; do . "$ZSH/custom/plugins/$p/$p.plugin.zsh"; done' >"$HOME/.oh-my-zsh/oh-my-zsh.sh"
    run zsh -ic 'echo "plugins=[$plugins]"'
    assert_success
    assert_output --partial "plugins=[git zsh-autosuggestions]"
    refute_output --partial "no such file"
}
