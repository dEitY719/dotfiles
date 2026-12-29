#!/usr/bin/env bats
# tests/bats/setup/vscode_sync.bats
# .vscode/sync-{push,pull}.sh on WSL where cmd.exe cannot run (#2687): missing
# from PATH (exit 127), or present with interop disabled (exit 126).

load '../test_helper'

setup() {
    setup_isolated_home
    BIN="${BATS_TEST_TMPDIR}/bin"
    mkdir -p "$BIN" "$HOME/vscode"
    # A copy: sync-pull writes next to itself.
    cp "${DOTFILES_ROOT}"/.vscode/sync-*.sh "${DOTFILES_ROOT}"/.vscode/*.json "$HOME/vscode/"
    export WSL_DISTRO_NAME=test PATH="${BIN}:/usr/bin:/bin"
}

teardown() {
    teardown_isolated_home
}

_interop_off() {
    printf '#!/bin/sh\nexit 126\n' >"$BIN/cmd.exe"
    chmod +x "$BIN/cmd.exe"
}

@test "sync-push: skips with exit 0 when cmd.exe is missing or cannot run" {
    run bash "$HOME/vscode/sync-push.sh"
    assert_success
    assert_output --partial "cmd.exe"
    assert_output --partial "건너뜁니다"
    _interop_off
    run bash "$HOME/vscode/sync-push.sh"
    assert_success
    assert_output --partial "건너뜁니다"
}

@test "sync-pull: says why and exits 1 when cmd.exe is missing or cannot run" {
    run bash "$HOME/vscode/sync-pull.sh"
    assert_failure 1
    assert_output --partial "Windows APPDATA 경로를 가져올 수 없습니다"
    _interop_off
    run bash "$HOME/vscode/sync-pull.sh"
    assert_failure 1
    assert_output --partial "Windows APPDATA 경로를 가져올 수 없습니다"
}
