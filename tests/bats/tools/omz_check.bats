#!/usr/bin/env bats
# tests/bats/tools/omz_check.bats
# Issue #2678 — a ~/.oh-my-zsh folder without oh-my-zsh.sh is not an installed
# oh-my-zsh for install_p10k.sh, install_zsh_autosuggestions.sh, _zsh_check_omz.
# Issue #2680 — the same goes for zsh-autosuggestions-help status.
# Issue #2705 — install_zsh_autosuggestions.sh never tells to edit ~/.zshrc.

load '../test_helper'

TOOLS_DIR="${DOTFILES_ROOT}/shell-common/tools/custom"

setup() {
    setup_isolated_home
    STUB_BIN="$BATS_TEST_TMPDIR/bin"
    export CALL_LOG="$BATS_TEST_TMPDIR/calls"
    mkdir -p "$STUB_BIN" "$HOME/.oh-my-zsh/custom"
    : >"$CALL_LOG"
    # Stubbed so a wrong answer can never reach the network or a package manager.
    local cmd
    for cmd in git sudo curl; do
        printf '#!/bin/sh\necho "%s $*" >>"$CALL_LOG"\n' "$cmd" >"$STUB_BIN/$cmd"
        chmod +x "$STUB_BIN/$cmd"
    done
    # No package manager knows the plugin, whatever this machine has installed.
    for cmd in dpkg rpm pacman; do
        printf '#!/bin/sh\nexit 1\n' >"$STUB_BIN/$cmd"
        chmod +x "$STUB_BIN/$cmd"
    done
}

teardown() {
    teardown_isolated_home
}

_install_omz() {
    : >"$HOME/.oh-my-zsh/oh-my-zsh.sh"
}

# Source install script $1 without running it, then run $2.
_run_installer_fn() {
    PATH="$STUB_BIN:$PATH" run_sourced_tool_script "$TOOLS_DIR" "./$1" "$2"
}

@test "AC-1: install_p10k.sh without oh-my-zsh.sh fails and clones no theme" {
    PATH="$STUB_BIN:$PATH" run bash "$TOOLS_DIR/install_p10k.sh" </dev/null
    assert_failure
    assert_output --partial "oh-my-zsh is not installed"
    [ ! -e "$HOME/.oh-my-zsh/custom/themes" ]
    run cat "$CALL_LOG"
    refute_output --partial "git clone"
}

@test "install_p10k.sh dependency check passes with oh-my-zsh.sh" {
    _install_omz
    _run_installer_fn install_p10k.sh _check_dependencies
    assert_success
}

@test "AC-2: autosuggestions git install without oh-my-zsh.sh clones to ~/.zsh" {
    _run_installer_fn install_zsh_autosuggestions.sh _install_git_method
    assert_success
    run cat "$CALL_LOG"
    assert_output "git clone https://github.com/zsh-users/zsh-autosuggestions $HOME/.zsh/zsh-autosuggestions"
}

@test "autosuggestions git install with oh-my-zsh.sh clones to the custom plugins" {
    _install_omz
    _run_installer_fn install_zsh_autosuggestions.sh _install_git_method
    assert_success
    run cat "$CALL_LOG"
    assert_output "git clone https://github.com/zsh-users/zsh-autosuggestions $HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
}

# Run the whole installer; $1 is the exit status of pkg_install (2 = no package).
_run_autosuggestions_installer() {
    _run_installer_fn install_zsh_autosuggestions.sh \
        "pkg_install() { return $1; }; install-zsh-autosuggestions"
    assert_success
    # ~/.zshrc is a tracked symlink (#2705); only ~/.zshrc.local may be named.
    refute_output --partial "plugins=("
    refute_output --regexp '~/\.zshrc([^.]|$)'
    assert_output --partial "exec zsh"
    # zshrc loads neither of these, so their source lines must be shown.
    assert_output --partial '$(brew --prefix)/share/zsh-autosuggestions/'
    assert_output --partial "/usr/share/zsh/plugins/zsh-autosuggestions/"
}

@test "#2705 AC-1: oh-my-zsh and package installs say exec zsh, not edit ~/.zshrc" {
    _run_autosuggestions_installer 0
    _install_omz
    _run_autosuggestions_installer 2
    assert_output --partial "Installing to Oh My Zsh custom plugins"
    assert_output --partial "The plugin loads automatically in a new zsh. Run: exec zsh"
}

@test "#2705 AC-2: a ~/.zsh clone puts its source line in ~/.zshrc.local" {
    _run_installer_fn install_zsh_autosuggestions.sh _install_git_method
    assert_success
    assert_output --partial "~/.zshrc.local"
    assert_output --partial "source ~/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh"
    _run_autosuggestions_installer 2
}

@test "a leftover custom plugin folder counts as installed only with oh-my-zsh.sh" {
    mkdir -p "$HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
    _run_installer_fn install_zsh_autosuggestions.sh _check_installed
    assert_failure 1
    _install_omz
    _run_installer_fn install_zsh_autosuggestions.sh _check_installed
    assert_success
    assert_output --partial "already installed via Oh My Zsh"
}

@test "a removed dpkg package with leftover config does not count as installed" {
    printf '#!/bin/sh\n[ "$1" = -l ] && echo "rc  zsh-autosuggestions" || echo "Status: deinstall ok config-files"\n' >"$STUB_BIN/dpkg"
    _run_installer_fn install_zsh_autosuggestions.sh _check_installed
    assert_failure 1
    local want
    for want in install hold; do # hold: "apt-mark hold" on an installed package
        printf '#!/bin/sh\necho "Status: %s ok installed"\n' "$want" >"$STUB_BIN/dpkg"
        _run_installer_fn install_zsh_autosuggestions.sh _check_installed
        assert_success
        assert_output --partial "already installed via package manager"
    done
}

@test "#2680 AC-1: help status finds the oh-my-zsh plugin without ZSH_CUSTOM (bash + zsh)" {
    _install_omz
    mkdir -p "$HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions" "$HOME/.zsh/zsh-autosuggestions"
    # The oh-my-zsh plugin wins over a clone, as in zshrc.
    : >"$HOME/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh"
    local runner
    for runner in run_in_bash run_in_zsh; do
        "$runner" _zsh_autosuggestions_help_rows_status
        assert_success
        assert_output --partial "zsh-autosuggestions is installed"
        assert_output --partial "Location: $HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
    done
}

@test "#2680 AC-2: help status ignores a leftover plugin folder without oh-my-zsh.sh (bash + zsh)" {
    export DOTFILES_HELP_STATIC=1 # hides this PC's system package
    mkdir -p "$HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
    export ZSH_CUSTOM="$HOME/.oh-my-zsh/custom"
    local runner
    for runner in run_in_bash run_in_zsh; do
        "$runner" _zsh_autosuggestions_help_rows_status
        assert_success
        assert_output --partial "zsh-autosuggestions is not installed"
    done
}

@test "#2680: help status reports a system package (bash + zsh)" {
    local system=/usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh
    [ -f "$system" ] || skip "no system zsh-autosuggestions"
    unset DOTFILES_HELP_STATIC
    local runner
    for runner in run_in_bash run_in_zsh; do
        "$runner" _zsh_autosuggestions_help_rows_status
        assert_success
        assert_output --partial "Location: $system"
    done
}

@test "#2680 AC-3: help status finds the ~/.zsh clone (bash + zsh)" {
    export DOTFILES_HELP_STATIC=1 # or a system package would win over the clone
    mkdir -p "$HOME/.zsh/zsh-autosuggestions"
    : >"$HOME/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh"
    local runner
    for runner in run_in_bash run_in_zsh; do
        "$runner" _zsh_autosuggestions_help_rows_status
        assert_success
        assert_output --partial "Location: $HOME/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh"
    done
}

@test "AC-3: _zsh_check_omz needs oh-my-zsh.sh and points to install-zsh (bash + zsh)" {
    local runner
    for runner in run_in_bash run_in_zsh; do
        rm -f "$HOME/.oh-my-zsh/oh-my-zsh.sh"
        "$runner" _zsh_check_omz
        assert_failure 1
        assert_output --partial "oh-my-zsh is not installed"
        assert_output --partial "install-zsh"
        _install_omz
        "$runner" _zsh_check_omz
        assert_success
    done
}
