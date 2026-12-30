#!/usr/bin/env bats
# tests/bats/functions/help_local_rc.bats
# ~/.zshrc and ~/.bashrc are symlinks into this repo, so help text must send
# users to the untracked ~/.zshrc.local / ~/.bashrc.local instead (#2707).

load '../test_helper'

setup() {
    setup_isolated_home
}

teardown() {
    teardown_isolated_home
}

_assert_local_rc_only() {
    assert_success
    assert_output --partial '~/.zshrc.local'
    refute_output --regexp '\.(zshrc|bashrc)([^.]|\.[^l]|$)'
}

_assert_install_help_matches_installer() {
    assert_success
    assert_output --partial 'git clone'
    assert_output --partial 'never edited'
    refute_output --regexp '[Pp]lugins array|cleaned up|backup'
}

@test "bash: zsh-autosuggestions-help names only the untracked rc file" {
    run_in_bash 'zsh_autosuggestions_help; zsh_autosuggestions_help --all'
    _assert_local_rc_only
    refute_output --partial 'before sourcing'
}

@test "zsh: zsh-autosuggestions-help names only the untracked rc file" {
    run_in_zsh 'zsh_autosuggestions_help; zsh_autosuggestions_help --all'
    _assert_local_rc_only
    refute_output --partial 'before sourcing'
}

@test "bash: fzf-help names only the untracked rc files" {
    run_in_bash 'fzf_help --all'
    _assert_local_rc_only
    assert_output --partial '~/.bashrc.local'
}

@test "zsh: fzf-help names only the untracked rc files" {
    run_in_zsh 'fzf_help --all'
    _assert_local_rc_only
    assert_output --partial '~/.bashrc.local'
}

@test "bash: zsh_autosuggestions_install_help describes what the installer does" {
    run_in_bash 'zsh_autosuggestions_install_help'
    _assert_install_help_matches_installer
}

@test "zsh: zsh_autosuggestions_install_help describes what the installer does" {
    run_in_zsh 'zsh_autosuggestions_install_help'
    _assert_install_help_matches_installer
}

@test "bash: zsh-autosuggestions status finds a Homebrew install and shows its source line" {
    local dir="$HOME/brew/share/zsh-autosuggestions"
    mkdir -p "$dir"
    touch "$dir/zsh-autosuggestions.zsh"
    run_in_bash "HOMEBREW_PREFIX='$HOME/brew' zsh_autosuggestions_help status"
    assert_success
    # The path, not just "is installed": a real /usr/share package would pass that.
    assert_output --partial "Location: $dir/zsh-autosuggestions.zsh"
    # zsh/zshrc does not load this location, so status must show the source line.
    assert_output --partial '~/.zshrc.local'
    assert_output --partial "source $dir/zsh-autosuggestions.zsh"
}
