#!/usr/bin/env bats
# tests/bats/tools/cp_wdown.bats
# cp_wdown finds the Windows Downloads folder through pwsh.exe, powershell.exe
# or cmd.exe, whose default output is the OEM code page, not UTF-8 (#2744).

load '../test_helper'

setup() {
    setup_isolated_home
    BIN="$HOME/bin"
    mkdir -p "$BIN" "$HOME/win"
    echo data >"$HOME/win/report.pdf"
    # Shadow the real Windows programs of a WSL host; each test enables one.
    for exe in pwsh.exe powershell.exe cmd.exe; do
        printf '#!/bin/sh\nexit 1\n' >"$BIN/$exe"
        chmod +x "$BIN/$exe"
    done
    PATH="$BIN:$PATH"
}

teardown() {
    teardown_isolated_home
}

# _wslpath <windows user>: knows only that exact Downloads path.
_wslpath() {
    cat >"$BIN/wslpath" <<EOS
#!/bin/sh
[ "\$2" = 'C:\Users\\$1\Downloads' ] && echo "$HOME/win"
EOS
    chmod +x "$BIN/wslpath"
}

# _cmd <windows user>: UTF-16LE with /u, else CP949, like the real cmd.exe.
_cmd() {
    _wslpath "$1"
    cat >"$BIN/cmd.exe" <<EOS
#!/bin/sh
[ "\$1" = /u ] && { enc=UTF-16LE; shift; } || enc=CP949
[ "\$1" = /c ] || exit 1
printf '%s\r\n' 'C:\Users\\$1' | iconv -f UTF-8 -t "\$enc"
EOS
}

# _ps <exe> <windows user>: CP949 unless the command sets a UTF-8 OutputEncoding
# before it prints the path.
_ps() {
    _wslpath "$2"
    cat >"$BIN/$1" <<EOS
#!/bin/sh
case "\$*" in
*'[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding;'*shell:Downloads*) enc=UTF-8 ;;
*) enc=CP949 ;;
esac
printf '%s\r\n' 'C:\Users\\$2\Downloads' | iconv -f UTF-8 -t "\$enc"
EOS
}

_copies_report() {
    run bash "$SHELL_COMMON/tools/custom/cp_wdown.sh" report.pdf
    assert_success
    cmp "$HOME/win/report.pdf" "$HOME/downloads/report.pdf"
}

@test "cp_wdown: one missing file among several copies the rest and exits 1" {
    run bash "$SHELL_COMMON/tools/custom/cp_wdown.sh" -s "$HOME/win" report.pdf absent.pdf
    assert_failure
    cmp "$HOME/win/report.pdf" "$HOME/downloads/report.pdf"
}

@test "cp_wdown: a failed cp among several copies the rest and exits 1" {
    mkdir "$HOME/win/folder"
    run bash "$SHELL_COMMON/tools/custom/cp_wdown.sh" -s "$HOME/win" folder report.pdf
    assert_failure
    cmp "$HOME/win/report.pdf" "$HOME/downloads/report.pdf"
}

@test "cp_wdown: dry run with a missing file exits 1" {
    run bash "$SHELL_COMMON/tools/custom/cp_wdown.sh" -n -s "$HOME/win" report.pdf absent.pdf
    assert_failure
    [ ! -e "$HOME/downloads/report.pdf" ]
}

@test "cp_wdown: quoted pattern is expanded in the source folder" {
    run bash "$SHELL_COMMON/tools/custom/cp_wdown.sh" -s "$HOME/win" '*.pdf'
    assert_success
    cmp "$HOME/win/report.pdf" "$HOME/downloads/report.pdf"
}

@test "cp_wdown: file name with brackets is matched literally" {
    echo data >"$HOME/win/report[1].pdf"
    run bash "$SHELL_COMMON/tools/custom/cp_wdown.sh" -s "$HOME/win" 'report[1].pdf'
    assert_success
    cmp "$HOME/win/report[1].pdf" "$HOME/downloads/report[1].pdf"
}

@test "cp_wdown: cmd.exe, ASCII user name" {
    _cmd kim
    _copies_report
}

@test "#2744: cp_wdown: cmd.exe, Korean user name" {
    _cmd 홍길동
    _copies_report
}

@test "cp_wdown: powershell.exe, ASCII user name" {
    _ps powershell.exe kim
    _copies_report
}

@test "#2744: cp_wdown: powershell.exe, Korean user name" {
    _ps powershell.exe 홍길동
    _copies_report
}

@test "cp_wdown: pwsh.exe, ASCII user name" {
    _ps pwsh.exe kim
    _copies_report
}

@test "#2744: cp_wdown: pwsh.exe, Korean user name" {
    _ps pwsh.exe 홍길동
    _copies_report
}
