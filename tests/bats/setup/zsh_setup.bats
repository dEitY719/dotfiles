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

@test "#2674 AC-2: zshrc without oh-my-zsh starts without a missing-file error" {
    command -v zsh >/dev/null || skip "zsh not installed"
    setup_isolated_home
    ln -s "$_BATS_REAL_DOTFILES_ROOT" "$HOME/dotfiles"
    ln -s "$_BATS_REAL_DOTFILES_ROOT/zsh/zshrc" "$HOME/.zshrc"
    run zsh -ic true
    assert_success
    refute_output --partial "no such file"
}

@test "#2674: zshrc still loads oh-my-zsh when it is installed" {
    command -v zsh >/dev/null || skip "zsh not installed"
    setup_isolated_home
    ln -s "$_BATS_REAL_DOTFILES_ROOT" "$HOME/dotfiles"
    ln -s "$_BATS_REAL_DOTFILES_ROOT/zsh/zshrc" "$HOME/.zshrc"
    mkdir "$HOME/.oh-my-zsh"
    echo 'echo omz-loaded' >"$HOME/.oh-my-zsh/oh-my-zsh.sh"
    run zsh -ic true
    assert_success
    assert_output --partial "omz-loaded"
}
