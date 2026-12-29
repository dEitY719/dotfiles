#!/usr/bin/env bats
# tests/bats/functions/setup_system_repos.bats
# shell-common/setup.d/system_repos.sh announces sudo only right before it
# uses it (#2681). The /etc paths are rewritten to a fixture directory.

load '../test_helper'

setup() {
    setup_isolated_home
    ETC="$TEST_TEMP_HOME/etc"
    BIN="$TEST_TEMP_HOME/bin"
    mkdir -p "$ETC/apt" "$ETC/yum.repos.d" "$BIN" "$TEST_TEMP_HOME/repo/apt"
    printf 'ID=ubuntu\nVERSION_CODENAME=noble\n' >"$ETC/os-release"
    echo "# MANAGED_BY_DOTFILES" >"$TEST_TEMP_HOME/repo/apt/sources.list.noble"
    sed "s|/etc/|$ETC/|g" "$_BATS_REAL_DOTFILES_ROOT/shell-common/setup.d/system_repos.sh" >"$TEST_TEMP_HOME/system_repos.sh"
    printf '#!/bin/sh\necho 1000\n' >"$BIN/id"
    printf '#!/bin/sh\necho "SUDO $*"\nexec "$@"\n' >"$BIN/sudo"
    printf '#!/bin/sh\n' >"$BIN/apt"
    cp "$BIN/apt" "$BIN/dnf"
    chmod +x "$BIN"/*
}

teardown() {
    teardown_isolated_home
}

_run_repo_fn() {
    run env PATH="$BIN:$PATH" DOTFILES_ROOT="$TEST_TEMP_HOME/repo" sh -c '
        . "$SHELL_COMMON/tools/ux_lib/ux_lib.sh"
        . "$1"
        shift
        "$@"
    ' _ "$TEST_TEMP_HOME/system_repos.sh" "$@"
}

@test "#2681: an unmanaged system repo file is left alone without a word about sudo" {
    echo "deb original" >"$ETC/apt/sources.list"
    _run_repo_fn setup_apt_config external
    assert_success
    assert_output --partial "not managed by dotfiles"
    refute_output --partial "sudo"

    printf 'ID=rhel\nVERSION_ID=8.6\n' >"$ETC/os-release"
    echo "[other]" >"$ETC/yum.repos.d/ds.repo"
    _run_repo_fn setup_rpm_config external
    assert_success
    assert_output --partial "not managed by dotfiles"
    refute_output --partial "sudo"
}

@test "#2681: a managed file announces sudo, then restores or removes it" {
    echo "# MANAGED_BY_DOTFILES" >"$ETC/apt/sources.list"
    echo "deb original" >"$ETC/apt/sources.list.backup.1"
    _run_repo_fn setup_apt_config public
    assert_success
    assert_output --partial "sudo will prompt for password"
    assert_output --partial "SUDO cp"
    [ "$(cat "$ETC/apt/sources.list")" = "deb original" ]

    printf 'ID=rhel\nVERSION_ID=8.6\n' >"$ETC/os-release"
    echo "# MANAGED_BY_DOTFILES" >"$ETC/yum.repos.d/ds.repo"
    _run_repo_fn setup_rpm_config public
    assert_success
    assert_output --partial "sudo will prompt for password"
    [ ! -e "$ETC/yum.repos.d/ds.repo" ]
}

@test "#2681: internal deploy backs up and copies with sudo; an unsupported release never mentions it" {
    echo "deb original" >"$ETC/apt/sources.list"
    _run_repo_fn setup_apt_config internal
    assert_success
    assert_output --partial "sudo will prompt for password"
    grep -q MANAGED_BY_DOTFILES "$ETC/apt/sources.list"
    [ "$(cat "$ETC"/apt/sources.list.backup.*)" = "deb original" ]
    _run_repo_fn setup_apt_config internal
    assert_success
    refute_output --partial "sudo"

    printf 'ID=ubuntu\nVERSION_CODENAME=focal\n' >"$ETC/os-release"
    _run_repo_fn setup_apt_config internal
    assert_success
    assert_output --partial "no apt config for 'focal'"
    refute_output --partial "sudo will prompt"
}
