#!/usr/bin/env bats
# tests/bats/setup/verify_config_files.bats
# scripts/verify-config-files.sh covers the settings.json of every enabled
# account on external/public PCs (#2664).

load '../test_helper'

VERIFY="${_BATS_REAL_DOTFILES_ROOT}/scripts/verify-config-files.sh"

setup() {
    setup_isolated_home
}

teardown() {
    teardown_isolated_home
}

_account_settings() { # _account_settings <account> <content>
    mkdir -p "$HOME/.claude-$1"
    printf '%s\n' "$2" >"$HOME/.claude-$1/settings.json"
}

@test "#2664 AC-7: a missing account settings.json warns and keeps exit 0" {
    local mode
    for mode in external public; do
        echo "$mode" >"$HOME/.dotfiles-setup-mode"
        _account_settings personal '{}'
        run "$VERIFY"
        assert_success
        assert_output --partial "OK: $HOME/.claude-personal/settings.json"
        assert_line --regexp "⚠.*$HOME/.claude-work/settings.json"
        assert_line --regexp "⚠.*$HOME/.claude-work1/settings.json"
    done
}

@test "#2664: every account settings.json present means no warning" {
    echo external >"$HOME/.dotfiles-setup-mode"
    local a
    for a in personal work work1; do _account_settings "$a" '{}'; done
    run "$VERIFY"
    assert_success
    refute_output --partial "⚠"
}

@test "#2664: a broken account settings.json fails like any other config file" {
    echo external >"$HOME/.dotfiles-setup-mode"
    _account_settings work '{broken'
    run "$VERIFY"
    assert_failure 1
    assert_output --partial "Invalid JSON: $HOME/.claude-work/settings.json"
}

@test "#2664: internal PCs and PCs without a mode have no account folders to check" {
    run "$VERIFY"
    assert_success
    refute_output --partial ".claude-"
    echo internal >"$HOME/.dotfiles-setup-mode"
    run "$VERIFY"
    assert_success
    refute_output --partial ".claude-"
}
