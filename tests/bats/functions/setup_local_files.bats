#!/usr/bin/env bats
# tests/bats/functions/setup_local_files.bats
# shell-common/setup.sh must never clobber real values in a *.local.sh (#1969):
# the tracked *.local.example templates now hold fake placeholders only, so a
# lost local file could not be regenerated. Fake values only in this file.

load '../test_helper'

setup() {
    setup_isolated_home

    FIXTURE_DOTFILES="$TEST_TEMP_HOME/dotfiles"
    ENV_DIR="$FIXTURE_DOTFILES/shell-common/env"
    mkdir -p "$ENV_DIR" "$FIXTURE_DOTFILES/shell-common/tools/ux_lib"
    cp "$_BATS_REAL_DOTFILES_ROOT/shell-common/setup.sh" \
       "$FIXTURE_DOTFILES/shell-common/setup.sh"
    copy_setup_lib "$FIXTURE_DOTFILES/shell-common"
    cp "$_BATS_REAL_DOTFILES_ROOT/shell-common/tools/ux_lib/ux_lib.sh" \
       "$FIXTURE_DOTFILES/shell-common/tools/ux_lib/ux_lib.sh"
    cp "$_BATS_REAL_DOTFILES_ROOT/shell-common/env/proxy.local.example" \
       "$_BATS_REAL_DOTFILES_ROOT/shell-common/env/security.local.example" \
       "$ENV_DIR/"
}

teardown() {
    teardown_isolated_home
}

# Source setup.sh (direct-exec guard skips main) and run the given functions.
run_setup_fn() {
    run bash --noprofile --norc -c "
        set -e
        cd '$FIXTURE_DOTFILES/shell-common'
        . './setup.sh'
        $*
    " </dev/null
}

@test "existing local file is kept byte-identical" {
    printf 'export http_proxy="http://real-proxy.test:3128"\n' >"$ENV_DIR/proxy.local.sh"
    cp "$ENV_DIR/proxy.local.sh" "$TEST_TEMP_HOME/expected"

    run_setup_fn copy_local_files internal
    assert_success
    assert_output --partial "Kept existing: env/proxy.local.sh"
    cmp "$ENV_DIR/proxy.local.sh" "$TEST_TEMP_HOME/expected"
}

@test "cleanup then install (mode re-run) restores real values, not the template" {
    printf 'export http_proxy="http://real-proxy.test:3128"\n' >"$ENV_DIR/proxy.local.sh"
    cp "$ENV_DIR/proxy.local.sh" "$TEST_TEMP_HOME/expected"

    run_setup_fn cleanup_local_files
    assert_success
    [ ! -f "$ENV_DIR/proxy.local.sh" ]

    run_setup_fn copy_local_files internal
    assert_success
    assert_output --partial "Restored: env/proxy.local.sh"
    cmp "$ENV_DIR/proxy.local.sh" "$TEST_TEMP_HOME/expected"
    [ ! -f "$ENV_DIR/proxy.backup.local.sh" ]
}

@test "fresh template copy warns that placeholders must be filled in" {
    run_setup_fn copy_local_files internal
    assert_success
    assert_output --partial "Created: env/proxy.local.sh"
    assert_output --partial "env/proxy.local.sh still has placeholder values"
    assert_output --partial "env/security.local.sh still has placeholder values"
}

@test "external mode leaves a moved-aside proxy backup alone" {
    printf 'export http_proxy="http://real-proxy.test:3128"\n' >"$ENV_DIR/proxy.local.sh"
    run_setup_fn cleanup_local_files
    run_setup_fn copy_local_files external
    assert_success
    [ ! -f "$ENV_DIR/proxy.local.sh" ]
    [ -f "$ENV_DIR/proxy.backup.local.sh" ]
}

@test "security toggles work on the placeholder template paths" {
    cp "$ENV_DIR/security.local.example" "$ENV_DIR/security.local.sh"
    run_setup_fn setup_security_config external
    assert_success
    grep -q '^CA_CERT="/usr/local/share/ca-certificates/example-ca.crt"' "$ENV_DIR/security.local.sh"
    grep -q '^SSL_CERT_FILE="/usr/local/share/' "$ENV_DIR/security.local.sh"

    run_setup_fn setup_security_config internal
    assert_success
    grep -q '^CA_CERT="/etc/ssl/certs/ca-certificates.crt"' "$ENV_DIR/security.local.sh"
    grep -q '^SSL_CERT_FILE="/usr/share/ca-certificates/' "$ENV_DIR/security.local.sh"
}

# --- #2664: external setup fills in the one installed CA --------------------

_install_ca() { # _install_ca <name>...: fake certificates in the CA dir
    mkdir -p "$DOTFILES_LOCAL_CA_DIR"
    local n
    for n in "$@"; do echo fake >"$DOTFILES_LOCAL_CA_DIR/$n"; done
}

@test "#2664 AC-1: external fills in the only installed CA, turns on native TLS, and keeps both on a re-run" {
    _install_ca corp-fake.crt
    local ca="$DOTFILES_LOCAL_CA_DIR/corp-fake.crt"
    run_setup_fn _pre_external
    assert_success
    assert_output --partial "$ca"
    refute_output --partial "security.local.sh still has placeholder values"
    grep -qx "CA_CERT=\"$ca\"" "$ENV_DIR/security.local.sh"
    grep -qx "SSL_CERT_FILE=\"$ca\"" "$ENV_DIR/security.local.sh"
    grep -qx "export UV_NATIVE_TLS=1" "$ENV_DIR/security.local.sh"
    # What a consumer gets, not only what the file says.
    run env -u SSL_CERT_FILE \
        sh -c '. "$1"; echo "$SSL_CERT_FILE $NODE_EXTRA_CA_CERTS $(printenv UV_NATIVE_TLS UV_SYSTEM_CERTS | paste -sd" " -)"' _ "$ENV_DIR/security.local.sh"
    assert_output "$ca $ca 1 1"

    cp "$ENV_DIR/security.local.sh" "$TEST_TEMP_HOME/expected"
    _install_ca second.crt # a later certificate must not undo the choice either
    run_setup_fn _pre_external
    assert_success
    cmp "$ENV_DIR/security.local.sh" "$TEST_TEMP_HOME/expected"
}

@test "#2681: external points at setup_crt.sh only while the configured CA is missing" {
    run_setup_fn setup_local_files external
    assert_success
    assert_output --partial "Run 'setup_crt.sh'"
    rm "$ENV_DIR/security.local.sh"
    _install_ca corp-fake.crt
    run_setup_fn setup_local_files external
    assert_success
    assert_output --partial "Using the installed CA"
    refute_output --partial "Run 'setup_crt.sh'"
}

@test "#2664 AC-1: a kept local file without the uv lines gets them added" {
    _install_ca corp-fake.crt
    grep -v '^#export UV_' "$ENV_DIR/security.local.example" >"$ENV_DIR/security.local.sh"
    run_setup_fn _pre_external
    assert_success
    [ "$(grep -cx "export UV_NATIVE_TLS=1" "$ENV_DIR/security.local.sh")" = 1 ]
    [ "$(grep -c 'export UV_SYSTEM_CERTS=' "$ENV_DIR/security.local.sh")" = 1 ]
    run sh -c '. "$1"; printenv UV_SYSTEM_CERTS' _ "$ENV_DIR/security.local.sh"
    assert_output "1"
}

@test "#2693: filling in the CA follows a UV_NATIVE_TLS=0 the user wrote" {
    _install_ca corp-fake.crt
    sed 's/^#export UV_NATIVE_TLS=1/export UV_NATIVE_TLS=0/' \
        "$ENV_DIR/security.local.example" >"$ENV_DIR/security.local.sh"
    run_setup_fn _pre_external
    assert_success
    assert_output --partial "Using the installed CA"
    run sh -c '. "$1"; printenv UV_NATIVE_TLS UV_SYSTEM_CERTS | paste -sd" " -' _ "$ENV_DIR/security.local.sh"
    assert_output "0 0"
}

# A PC set up before #2693: its own CA is already in place, so the CA fill-in is
# skipped, and only the variable uv 0.14 ignores is on.
_old_security_local() {
    {
        printf 'CA_CERT="/usr/local/share/ca-certificates/mine.crt"\n'
        printf 'SSL_CERT_FILE="/usr/local/share/ca-certificates/mine.crt"\n'
        printf '%s\n' "$@"
    } >"$ENV_DIR/security.local.sh"
}

@test "#2693 AC-2: a file with only UV_NATIVE_TLS gets UV_SYSTEM_CERTS once, same value" {
    local val
    for val in 'export UV_NATIVE_TLS=1' 'export UV_NATIVE_TLS=true' 'export UV_NATIVE_TLS="1" # proxy' \
        'export UV_NATIVE_TLS=$(echo 1)' 'UV_NATIVE_TLS=1; export UV_NATIVE_TLS' \
        $'if true; then\n    export  UV_NATIVE_TLS=1\nfi' '[ -z "" ] && export UV_NATIVE_TLS=1'; do
        _old_security_local "$val"
        cp "$ENV_DIR/security.local.sh" "$TEST_TEMP_HOME/before"
        run_setup_fn _pre_external
        assert_success
        # Only added to: every line that was there still is, unchanged.
        ! diff "$TEST_TEMP_HOME/before" "$ENV_DIR/security.local.sh" | grep '^<' || fail "$val: changed a line"
        [ "$(grep -c 'export UV_SYSTEM_CERTS=' "$ENV_DIR/security.local.sh")" = 1 ]
        run sh -c '. "$1"; echo "$UV_NATIVE_TLS $(printenv UV_SYSTEM_CERTS)"' _ "$ENV_DIR/security.local.sh"
        [ "${lines[0]% *}" = "${lines[0]#* }" ] || fail "$val: $output"

        cp "$ENV_DIR/security.local.sh" "$TEST_TEMP_HOME/expected"
        run_setup_fn _pre_external
        assert_success
        cmp "$ENV_DIR/security.local.sh" "$TEST_TEMP_HOME/expected"
    done
    # A value written above the added line later on still wins.
    sed -i '1i export UV_SYSTEM_CERTS=0' "$ENV_DIR/security.local.sh"
    run sh -c '. "$1"; printenv UV_SYSTEM_CERTS' _ "$ENV_DIR/security.local.sh"
    assert_output "0"
}

@test "#2693: a UV_SYSTEM_CERTS the user wrote, or UV_NATIVE_TLS left off, adds nothing" {
    local lines_in
    for lines_in in $'export UV_SYSTEM_CERTS=0\nexport UV_NATIVE_TLS=1' \
        $'  export UV_SYSTEM_CERTS=0\nexport UV_NATIVE_TLS=1' '#export UV_NATIVE_TLS=1'; do
        _old_security_local "$lines_in"
        cp "$ENV_DIR/security.local.sh" "$TEST_TEMP_HOME/expected"
        run_setup_fn _pre_external
        assert_success
        cmp "$ENV_DIR/security.local.sh" "$TEST_TEMP_HOME/expected"
    done
}

@test "#2664 AC-2: no CA, several CAs or an unsafe file name keep the placeholder and the warning" {
    local names
    for names in "" "a.crt b.crt" 'a$(id).crt'; do
        rm -rf "$DOTFILES_LOCAL_CA_DIR" "$ENV_DIR/security.local.sh"
        # shellcheck disable=SC2086  # word list
        [ -z "$names" ] || _install_ca $names
        run_setup_fn setup_local_files external
        assert_success
        assert_output --partial "security.local.sh still has placeholder values"
        grep -q '^CA_CERT=".*/example-ca.crt"' "$ENV_DIR/security.local.sh"
        grep -q '^SSL_CERT_FILE=".*/example-ca.crt"' "$ENV_DIR/security.local.sh"
        grep -q '^#export UV_NATIVE_TLS=1' "$ENV_DIR/security.local.sh"
        grep -q '^#export UV_SYSTEM_CERTS=1' "$ENV_DIR/security.local.sh"
    done
}

@test "#2664: a dangling .crt link is not filled in as the installed CA" {
    mkdir -p "$DOTFILES_LOCAL_CA_DIR"
    ln -s "$TEST_TEMP_HOME/gone" "$DOTFILES_LOCAL_CA_DIR/stale.crt"
    run_setup_fn setup_local_files external
    assert_success
    grep -q '^CA_CERT=".*/example-ca.crt"' "$ENV_DIR/security.local.sh"
}

@test "#2664 AC-2: a value the user filled in is never replaced" {
    _install_ca corp-fake.crt
    local var
    for var in CA_CERT SSL_CERT_FILE; do
        sed "s|^#*$var=\"/usr/local/.*|$var=\"/usr/local/share/ca-certificates/mine.crt\"|" \
            "$ENV_DIR/security.local.example" >"$ENV_DIR/security.local.sh"
        run_setup_fn setup_local_files external
        assert_success
        grep -qx "$var=\"/usr/local/share/ca-certificates/mine.crt\"" "$ENV_DIR/security.local.sh"
        ! grep -q "corp-fake" "$ENV_DIR/security.local.sh" || fail "$var: filled in over a user value"
    done
}

@test "#2664: internal setup never fills in the installed CA" {
    _install_ca corp-fake.crt
    run_setup_fn setup_local_files internal
    assert_success
    ! grep -q "corp-fake" "$ENV_DIR/security.local.sh"
}

@test "tracked env templates carry only placeholder hosts" {
    run grep -E '^export (http_proxy|https_proxy)=' \
        "$_BATS_REAL_DOTFILES_ROOT/shell-common/env/proxy.local.example"
    assert_success
    ! printf '%s\n' "$output" | grep -v 'proxy\.example\.invalid'
}
