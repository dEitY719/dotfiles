#!/usr/bin/env bats
# tests/bats/init/dotenv.bats
# Issue #2598 — env/dotenv.sh sourced the checkout's real .env in tests, so
# secret_run*.bats failed and printed its values. It must honor
# DOTFILES_SKIP_LOCAL_ENV like the *.local.sh loaders (#2031).

load '../test_helper'

setup() {
    setup_isolated_home
    printf 'export DOTENV_PROBE=loaded\n' >"$HOME/.env"
}

teardown() {
    teardown_isolated_home
}

# Source env/dotenv.sh in shell $1 with DOTFILES_ROOT at the fixture; the
# remaining arguments go to env(1).
_source_dotenv() {
    local sh="$1"
    shift
    command -v "$sh" >/dev/null 2>&1 || skip "$sh not installed"
    run env -u DOTENV_PROBE "$@" DOTFILES_ROOT="$HOME" DOTFILES_FORCE_INIT=1 \
        "$sh" -c ". '${SHELL_COMMON}/env/dotenv.sh'; echo \"[\${DOTENV_PROBE-}]\""
    assert_success
}

@test "dotenv.sh: DOTFILES_SKIP_LOCAL_ENV=1 does not load .env (bash)" {
    _source_dotenv bash DOTFILES_SKIP_LOCAL_ENV=1
    assert_output "[]"
}

@test "dotenv.sh: DOTFILES_SKIP_LOCAL_ENV=1 does not load .env (zsh)" {
    _source_dotenv zsh DOTFILES_SKIP_LOCAL_ENV=1
    assert_output "[]"
}

@test "dotenv.sh: loads .env when DOTFILES_SKIP_LOCAL_ENV is unset (bash)" {
    _source_dotenv bash -u DOTFILES_SKIP_LOCAL_ENV
    assert_output "[loaded]"
}

@test "dotenv.sh: loads .env when DOTFILES_SKIP_LOCAL_ENV is unset (zsh)" {
    _source_dotenv zsh -u DOTFILES_SKIP_LOCAL_ENV
    assert_output "[loaded]"
}
