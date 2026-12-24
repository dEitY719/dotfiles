#!/usr/bin/env bats
# tests/bats/integrations/postgresql_input_checks.bats
# postgresql.sh input checks moved from [[ =~ ]] / [[ -ge ]] to POSIX case and
# [ ] (#2335). Pins what they accept and reject, in bash and zsh.

load '../test_helper'

setup() {
    setup_isolated_home
    mkdir -p "$HOME/.config"
    printf '%s\n' '# comment' 'one db1 u1 p1' 'two-x db2 u2 p2' 'bad.x db3 u3 p3' \
        >"$HOME/.config/pg_services.list"
}

teardown() {
    teardown_isolated_home
}

# Run $1 in both shells after sourcing postgresql.sh; the outputs must match.
_run_both() {
    local prelude ref
    prelude='. "$SHELL_COMMON/tools/ux_lib/ux_lib.sh"; . "$SHELL_COMMON/tools/integrations/postgresql.sh"; '
    ref=$(NO_COLOR=1 DOTFILES_FORCE_INIT=1 bash --noprofile --norc -c "$prelude$1" 2>&1) || true
    NO_COLOR=1 DOTFILES_FORCE_INIT=1 run zsh -f -c "$prelude$1"
    [ "$output" = "$ref" ] || {
        printf 'bash:\n%s\nzsh:\n%s\n' "$ref" "$output"
        return 1
    }
}

@test "_validate_identifier accepts only [A-Za-z0-9_], 1 to 63 characters" {
    _run_both 'n63=$(printf "%063d" 0); nl="a
b"
        for v in ok_1 A "$n63" "" a-b "a b" "a;b" "a*" "$nl" "${n63}0"; do
            if _validate_identifier "$v" Name >/dev/null 2>&1; then echo yes; else echo no; fi
        done'
    [ "$(printf '%s' "$output" | tr '\n' ' ')" = "yes yes yes no no no no no no no" ]
}

@test "pg_service.conf skips a service name with unsafe characters" {
    _run_both 'grep "^\[" "$HOME/.pg_service.conf"'
    [ "$output" = "[one]
[two-x]" ]
}

@test "psql_del rejects a non-number, an empty and an out-of-range selection" {
    local sel
    for sel in x -1 '' 3 99999999999999999999; do
        _run_both "printf '%s\n' '$sel' | psql_del --dry-run"
        assert_output --partial 'Invalid selection.'
        refute_output --partial 'Selected:'
    done
}

@test "psql_del takes the last index and quits on q" {
    _run_both "printf '%s\n' 2 n | psql_del --dry-run"
    assert_output --partial "Would remove 'bad.x'"
    _run_both "printf 'q\n' | psql_del --dry-run"
    refute_output --partial 'Selected:'
    refute_output --partial 'Invalid'
}

@test "psql_del reads a leading-zero selection as decimal" {
    printf 's%s db u p\n' 0 1 2 3 4 5 6 7 8 9 10 >"$HOME/.config/pg_services.list"
    _run_both "printf '%s\n' 010 n | psql_del --dry-run"
    assert_output --partial "Would remove 's10'"
    _run_both "printf '%s\n' 09 n | psql_del --dry-run"
    assert_output --partial "Would remove 's9'"
}

@test "psql_del removes only the exact name, not regex matches" {
    printf '%s\n' 'a.b db u p' 'axb db u p' >"$HOME/.config/pg_services.list"
    _run_both "printf '%s\n' 0 n | psql_del >/dev/null 2>&1; cat \"\$PG_SERVICES_FILE\"; printf '%s\n' 'a.b db u p' 'axb db u p' >\"\$PG_SERVICES_FILE\""
    [ "$output" = "axb db u p" ]
}

@test "loading defines no alias for unsafe names and leaks no password" {
    _run_both 'command -v psql_one >/dev/null && echo one; command -v psql_bad.x >/dev/null || echo no-bad; echo "pass=${pass-}"'
    [ "$output" = "one
no-bad
pass=" ]
}

@test "psql_del reports a failed write and keeps the services file" {
    _run_both 'mkdir -p "$PG_SERVICES_FILE.tmp"; printf "%s\n" 0 n | psql_del >/dev/null 2>&1; echo "rc=$?"; grep -c "^one " "$PG_SERVICES_FILE"'
    [ "$output" = "rc=1
1" ]
}

@test "psql_sync skips a database name that cannot be a service name" {
    _run_both '_admin_sql() { echo my.db; }; psql_sync </dev/null'
    assert_output --partial "Skipped 'my.db'"
    refute_output --partial 'Found untracked'
}
