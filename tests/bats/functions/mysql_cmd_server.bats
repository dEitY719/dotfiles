#!/usr/bin/env bats
# tests/bats/functions/mysql_cmd_server.bats
# mysql_cmd / mysql_server must behave the same in bash and zsh (#2333). They
# used bash associative arrays, so zsh died with "bad substitution".

load '../test_helper'

MYSQL_SH="${BATS_TEST_DIRNAME}/../../../shell-common/tools/integrations/mysql.sh"

setup() {
    setup_isolated_home
    STUB_BIN="$HOME/stub-bin"
    CALL_LOG="$HOME/calls.log"
    mkdir -p "$STUB_BIN"
    for bin in mysql sudo; do
        printf '#!/bin/sh\necho "%s $*" >>"%s"\necho row\n' "$bin" "$CALL_LOG" >"$STUB_BIN/$bin"
        chmod +x "$STUB_BIN/$bin"
    done
    export PATH="$STUB_BIN:$PATH"
}

teardown() {
    teardown_isolated_home
}

@test "mysql_cmd without arguments lists every command, exit 0, same output (bash + zsh)" {
    local runner key bash_output=""
    for runner in run_in_bash run_in_zsh; do
        "$runner" "mysql_cmd"
        assert_success
        refute_output --partial "bad substitution"
        refute_output --partial "shift count"
        for key in databases tables version describe status uptime processlist engines variables; do
            assert_output --partial "$key: "
        done
        assert_output --partial "DESCRIBE {arg}; (requires argument)"
        [ -n "$bash_output" ] || bash_output="$output"
    done
    [ "$output" = "$bash_output" ]
    [ ! -e "$CALL_LOG" ]
}

@test "mysql_server without arguments lists every action, exit 0, same output (bash + zsh)" {
    local runner key bash_output=""
    for runner in run_in_bash run_in_zsh; do
        "$runner" "mysql_server"
        assert_success
        refute_output --partial "bad substitution"
        assert_output --partial "<start|stop|restart|status|reload>"
        for key in start stop restart status reload; do
            assert_output --partial "$key - "
        done
        [ -n "$bash_output" ] || bash_output="$output"
    done
    [ "$output" = "$bash_output" ]
    [ ! -e "$CALL_LOG" ]
}

@test "mysql_cmd builds the SQL: template, {arg} template, raw SQL (bash + zsh)" {
    local runner
    for runner in run_in_bash run_in_zsh; do
        rm -f "$CALL_LOG"
        "$runner" "mysql_cmd dmc_dev version; mysql_cmd dmc_dev variables 'a&b'; mysql_cmd dmc_dev describe t1; mysql_cmd dmc_dev SELECT 1; mysql_cmd dmc_dev 'SELECT 2;'"
        assert_success
        run cat "$CALL_LOG"
        assert_line --index 0 "mysql --defaults-group-suffix=_dmc_dev -e SELECT VERSION();"
        assert_line --index 1 "mysql --defaults-group-suffix=_dmc_dev -e SHOW VARIABLES LIKE 'a&b%';"
        assert_line --index 2 "mysql --defaults-group-suffix=_dmc_dev -N -s -e DESCRIBE t1;"
        assert_line --index 3 "mysql --defaults-group-suffix=_dmc_dev -e SELECT 1;"
        assert_line --index 4 "mysql --defaults-group-suffix=_dmc_dev -e SELECT 2;"
    done
}

@test "mysql_cmd / mysql_server reject bad input without calling a CLI (bash + zsh)" {
    local runner call
    for runner in run_in_bash run_in_zsh; do
        for call in "mysql_cmd dmc_dev" "mysql_cmd nope version" "mysql_cmd dmc_dev describe" "mysql_server nope" "mysql_cmd '' version" "mysql_server ''"; do
            "$runner" "$call"
            assert_failure 1
        done
    done
    [ ! -e "$CALL_LOG" ]
}

@test "mysql_cmd describe keeps the client's failure status (bash + zsh)" {
    printf '#!/bin/sh\nexit 2\n' >"$STUB_BIN/mysql"
    local runner
    for runner in run_in_bash run_in_zsh; do
        "$runner" "mysql_cmd dmc_dev describe t1"
        assert_failure 2
        refute_output --partial "does not exist"
    done
}

@test "mysql helpers leave no loop variables, password included, in the shell (bash + zsh)" {
    local runner
    for runner in run_in_bash run_in_zsh; do
        "$runner" 'mysql_list >/dev/null; mysql_cmd dmc_dev version >/dev/null; echo "left=${entry-}${s-}${service_name-}${db_name-}${db_user-}${db_pass-}${alias_name-}"'
        assert_success
        assert_line "left="
    done
}

@test "mysql_server runs a known action through sudo service (bash + zsh)" {
    local runner
    for runner in run_in_bash run_in_zsh; do
        rm -f "$CALL_LOG"
        "$runner" "mysql_server restart"
        assert_success
        run cat "$CALL_LOG"
        assert_output "sudo service mysql restart"
    done
}

@test "mysql.sh keeps no bash-only associative array, indirect expansion or [[ ]]" {
    run grep -nE 'declare -A|\$\{!|\[\[' "$MYSQL_SH"
    assert_failure 1
}
