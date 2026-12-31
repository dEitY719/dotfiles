#!/usr/bin/env bats
# pyenv/setup.sh: clones pyenv once, never touches an existing one.

load '../test_helper'

setup() {
    setup_isolated_home
    STUB_DIR="$TEST_TEMP_HOME/stub-bin"
    CALL_LOG="$TEST_TEMP_HOME/calls.log"
    mkdir -p "$STUB_DIR"
    : >"$CALL_LOG"
    printf '#!/bin/sh\necho "$*" >>"%s"\n' "$CALL_LOG" >"$STUB_DIR/git"
    chmod +x "$STUB_DIR/git"
}

teardown() {
    teardown_isolated_home
}

@test "pyenv setup clones into ~/.pyenv when missing" {
    PATH="$STUB_DIR:$PATH" run bash "$DOTFILES_ROOT/pyenv/setup.sh"
    assert_success
    grep -qF "clone https://github.com/pyenv/pyenv.git $HOME/.pyenv" "$CALL_LOG"
}

@test "pyenv setup skips an existing pyenv" {
    mkdir -p "$HOME/.pyenv/bin"
    printf '#!/bin/sh\n' >"$HOME/.pyenv/bin/pyenv"
    chmod +x "$HOME/.pyenv/bin/pyenv"
    PATH="$STUB_DIR:$PATH" run bash "$DOTFILES_ROOT/pyenv/setup.sh"
    assert_success
    [ ! -s "$CALL_LOG" ]
}
