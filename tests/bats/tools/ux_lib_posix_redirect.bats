#!/usr/bin/env bats
# tests/bats/tools/ux_lib_posix_redirect.bats
# #2334: dash parses `cmd &>file` as `cmd &` plus `>file`, so a check always
# returned 0 and command output escaped the redirect. ux_lib.sh is loaded by
# #!/bin/sh scripts, so these calls must behave the same in dash, bash and zsh.

load '../test_helper'

# $1 = dash | bash | zsh, $2 = ux_lib call to evaluate
_run_ux() {
    command -v "$1" >/dev/null 2>&1 || skip "$1 not installed"
    local rc_flag=""
    [ "$1" != zsh ] || rc_flag="-f"
    run "$1" $rc_flag -c "NO_COLOR=1
        . '${_BATS_REAL_DOTFILES_ROOT}/shell-common/tools/ux_lib/ux_lib.sh'
        $2" </dev/null
}

_assert_require() {
    _run_ux "$1" 'ux_require sh'
    assert_success
    assert_output ""

    _run_ux "$1" 'ux_require no_such_tool_xyz'
    assert_failure 1
    assert_output --partial "no_such_tool_xyz is required but not installed"
}

_assert_spinner() {
    _run_ux "$1" 'ux_with_spinner "Task" "echo captured; exit 3"'
    assert_failure 3
    assert_output --partial "Task failed (exit code: 3)"
    # Replayed from the log, so it sits after the header, not in the spinner.
    assert_output --regexp 'Error output ---.*captured'
}

@test "ux_require: installed rc=0, missing rc=1 (dash)" { _assert_require dash; }
@test "ux_require: installed rc=0, missing rc=1 (bash)" { _assert_require bash; }
@test "ux_require: installed rc=0, missing rc=1 (zsh)" { _assert_require zsh; }

@test "ux_with_spinner: keeps the exit code and logs output (dash)" { _assert_spinner dash; }
@test "ux_with_spinner: keeps the exit code and logs output (bash)" { _assert_spinner bash; }
@test "ux_with_spinner: keeps the exit code and logs output (zsh)" { _assert_spinner zsh; }

_assert_caller_state() {
    _run_ux "$1" 'set -C; trap "echo caller-trap" EXIT; ux_with_spinner "Task" true'
    assert_success
    assert_output --partial "Task completed"
    assert_output --partial "caller-trap"
}

@test "ux_with_spinner: works under noclobber, keeps caller trap (dash)" { _assert_caller_state dash; }
@test "ux_with_spinner: works under noclobber, keeps caller trap (bash)" { _assert_caller_state bash; }
@test "ux_with_spinner: works under noclobber, keeps caller trap (zsh)" { _assert_caller_state zsh; }

# Under the caller's set -e the log must still be replayed and removed.
_assert_errexit_replay() {
    _run_ux "$1" 'set -e; ux_with_spinner "Task" "echo captured; exit 3"'
    assert_failure 3
    assert_output --regexp 'Error output ---.*captured'
}

@test "ux_with_spinner: replays the log under set -e (dash)" { _assert_errexit_replay dash; }
@test "ux_with_spinner: replays the log under set -e (bash)" { _assert_errexit_replay bash; }
@test "ux_with_spinner: replays the log under set -e (zsh)" { _assert_errexit_replay zsh; }

@test "ux_with_progress: runs the command when ux_progress.py is not found (dash)" {
    # The python3 stub makes the rich check pass; only the missing file remains.
    _run_ux dash 'python3() { :; }; UX_LIB_DIR=/nonexistent
        ux_with_progress "Task" "exit 3"'
    assert_failure 3
}

@test "UX_LIB_DIR points at the ux_lib directory (dash)" {
    _run_ux dash '[ -f "$UX_LIB_DIR/ux_progress.py" ]'
    assert_success
}

@test "ux_enable_error_trap: stops on the first failure (dash)" {
    _run_ux dash 'ux_enable_error_trap; echo before; false; echo after'
    assert_failure 1
    assert_output "before"
}

@test "ux_lib.sh has no bash-only &> redirection" {
    run grep -n '&>' "${_BATS_REAL_DOTFILES_ROOT}/shell-common/tools/ux_lib/ux_lib.sh"
    assert_failure 1
}
