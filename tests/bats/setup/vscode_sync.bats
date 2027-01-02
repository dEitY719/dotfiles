#!/usr/bin/env bats
# tests/bats/setup/vscode_sync.bats
# .vscode/sync-{push,pull}.sh on WSL where cmd.exe cannot run (#2687): missing
# from PATH (exit 127), or present with interop disabled (exit 126). Also a
# non-ASCII %APPDATA%, which cmd.exe prints in the OEM code page (#2742).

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

# _appdata <windows user>: cmd.exe answers like the real one, UTF-16LE with /u,
# else the OEM code page (CP949). wslpath knows only that exact path.
_appdata() {
    WIN_USER_DIR="$HOME/roaming/Code/User"
    mkdir -p "$WIN_USER_DIR"
    cat >"$BIN/cmd.exe" <<EOS
#!/bin/sh
[ "\$1" = /u ] && { enc=UTF-16LE; shift; } || enc=CP949
[ "\$2" = exit ] && exit 0
printf '%s\r\n' 'C:\Users\\$1\AppData\Roaming' | iconv -f UTF-8 -t "\$enc"
EOS
    cat >"$BIN/wslpath" <<EOS
#!/bin/sh
[ "\$1" = 'C:\Users\\$1\AppData\Roaming' ] && echo "$HOME/roaming"
EOS
    chmod +x "$BIN/cmd.exe" "$BIN/wslpath"
}

_push_writes_appdata() {
    _appdata "$1"
    run bash "$HOME/vscode/sync-push.sh"
    assert_success
    cmp "$HOME/vscode/base.json" "$WIN_USER_DIR/settings.json"
    cmp "$HOME/vscode/keybindings.json" "$WIN_USER_DIR/keybindings.json"
}

_pull_reads_appdata() {
    _appdata "$1"
    echo '{"from": "windows"}' >"$WIN_USER_DIR/settings.json"
    run bash "$HOME/vscode/sync-pull.sh"
    assert_success
    cmp "$WIN_USER_DIR/settings.json" "$HOME/vscode/base.json"
}

@test "sync-push: writes to an ASCII %APPDATA%" {
    _push_writes_appdata kim
}

@test "#2742: sync-push writes to a Korean %APPDATA%" {
    _push_writes_appdata 홍길동
}

@test "sync-pull: reads from an ASCII %APPDATA%" {
    _pull_reads_appdata kim
}

@test "#2742: sync-pull reads from a Korean %APPDATA%" {
    _pull_reads_appdata 홍길동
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
