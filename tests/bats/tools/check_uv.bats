#!/usr/bin/env bats
# tests/bats/tools/check_uv.bats
# check_uv.sh reports leftover uv.toml links and mode/env mismatches (#2495).

load '../test_helper'

setup() {
    setup_isolated_home
    CHECK_UV="${SHELL_COMMON}/tools/custom/check_uv.sh"
    UV_CONF="$HOME/.config/uv/uv.toml"
    URL="https://registry.corp-fake.test/simple"
    mkdir -p "$HOME/.config/uv"
}

teardown() {
    teardown_isolated_home
}

@test "check_uv files: a leftover dotfiles link is reported as drift, dangling or not" {
    ln -s "$HOME/dotfiles/uv/uv.toml.internal" "$UV_CONF"
    run bash "$CHECK_UV" files
    assert_success
    assert_output --partial "Drift"
    mkdir -p "$HOME/dotfiles/uv"
    printf 'system-certs = true\n' >"$HOME/dotfiles/uv/uv.toml.internal.local"
    ln -sfn "$HOME/dotfiles/uv/uv.toml.internal.local" "$UV_CONF"
    run bash "$CHECK_UV" files
    assert_output --partial "Drift"
}

@test "check_uv connectivity: a TOML comment is not tested as a URL" {
    printf 'extra-index-url = ["http://127.0.0.1:1/simple"] # mirror\n' >"$UV_CONF"
    # test mode makes init.sh return before it defines have_command
    run env DOTFILES_TEST_MODE=0 bash "$CHECK_UV" connectivity
    assert_output --partial "Extra Index: http://127.0.0.1:1/simple"
    refute_output --partial "Extra Index: mirror"
}

@test "check_uv files: no file or a user file is not drift" {
    run bash "$CHECK_UV" files
    assert_success
    refute_output --partial "Drift"
    printf 'system-certs = true\n' >"$UV_CONF"
    run bash "$CHECK_UV" files
    assert_success
    refute_output --partial "Drift"
    assert_output --partial "user-managed"
}

@test "check_uv env: mode and UV_EXTRA_INDEX_URL agreement" {
    run env DOTFILES_SETUP_MODE=external bash "$CHECK_UV" env
    assert_output --partial "matches setup mode: external"
    run env DOTFILES_SETUP_MODE=external UV_EXTRA_INDEX_URL="$URL" bash "$CHECK_UV" env
    assert_output --partial "Mismatch"
    run env DOTFILES_SETUP_MODE=internal bash "$CHECK_UV" env
    assert_output --partial "Mismatch"
    assert_output --partial "DOTFILES_UV_EXTRA_INDEX_URL"
    run env DOTFILES_SETUP_MODE=internal DOTFILES_UV_EXTRA_INDEX_URL="$URL" \
        UV_EXTRA_INDEX_URL="$URL" bash "$CHECK_UV" env
    assert_output --partial "matches setup mode: internal"
    run env DOTFILES_SETUP_MODE=internal DOTFILES_UV_EXTRA_INDEX_URL="$URL" \
        UV_EXTRA_INDEX_URL=https://other.test/simple bash "$CHECK_UV" env
    assert_output --partial "Mismatch"
}

@test "check_uv env: shows both the current and the uv < 0.11 TLS variable (#2687)" {
    run env UV_SYSTEM_CERTS=1 UV_NATIVE_TLS=true bash "$CHECK_UV" env
    assert_output --regexp 'UV_SYSTEM_CERTS +: 1'
    assert_output --regexp 'UV_NATIVE_TLS +: true'
}
