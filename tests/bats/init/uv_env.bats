#!/usr/bin/env bats
# tests/bats/init/uv_env.bats
# shell-common/env/uv.sh derives uv's registry settings from the setup mode (#2495).

load '../test_helper'

setup() {
    setup_isolated_home
}

teardown() {
    teardown_isolated_home
}

URL="https://registry.corp-fake.test/simple"

# Source uv.sh with extra env assignments; print "<index>|<system-certs>".
_source_uv() {
    run env DOTFILES_FORCE_INIT=1 "$@" \
        bash -c ". '${SHELL_COMMON}/env/uv.sh'; printf '%s|%s' \"\${UV_EXTRA_INDEX_URL-unset}\" \"\${UV_SYSTEM_CERTS-unset}\""
}

@test "uv.sh: external/public/no mode export nothing" {
    for mode in external public ""; do
        _source_uv DOTFILES_SETUP_MODE="$mode" DOTFILES_UV_EXTRA_INDEX_URL="$URL"
        assert_success
        assert_output "unset|unset"
    done
}

@test "uv.sh: internal exports the index URL and system certs" {
    _source_uv DOTFILES_SETUP_MODE=internal DOTFILES_UV_EXTRA_INDEX_URL="$URL"
    assert_success
    assert_output "$URL|1"
}

@test "uv.sh: internal with an empty or placeholder URL exports no index" {
    _source_uv DOTFILES_SETUP_MODE=internal
    assert_output "unset|1"
    placeholder="$(sed -n 's/^export DOTFILES_UV_EXTRA_INDEX_URL="\(.*\)"/\1/p' "${SHELL_COMMON}/env/internal.local.example")"
    [ -n "$placeholder" ]
    _source_uv DOTFILES_SETUP_MODE=internal DOTFILES_UV_EXTRA_INDEX_URL="$placeholder"
    assert_output "unset|1"
}

@test "uv.sh: keeps pre-set UV_* values in every mode" {
    for mode in internal external public; do
        _source_uv DOTFILES_SETUP_MODE="$mode" DOTFILES_UV_EXTRA_INDEX_URL="$URL" \
            UV_EXTRA_INDEX_URL=https://mine.test/simple UV_SYSTEM_CERTS=0
        assert_output "https://mine.test/simple|0"
    done
}

@test "uv.sh: an inherited export of ours follows mode and URL changes" {
    _source_uv DOTFILES_SETUP_MODE=external UV_EXTRA_INDEX_URL="$URL" DOTFILES_UV_EXPORTED_INDEX="$URL"
    assert_output "unset|unset"
    _source_uv DOTFILES_SETUP_MODE=internal UV_EXTRA_INDEX_URL="$URL" DOTFILES_UV_EXPORTED_INDEX="$URL" \
        DOTFILES_UV_EXTRA_INDEX_URL=https://new.test/simple
    assert_output "https://new.test/simple|1"
}

@test "uv.sh: the env loader picks the URL up from internal.local.sh (bash and zsh)" {
    fx="$TEST_TEMP_HOME/shell-common"
    mkdir -p "$fx/env" "$fx/util"
    cp "${SHELL_COMMON}/env/internal.sh" "${SHELL_COMMON}/env/uv.sh" "$fx/env/"
    cp "${SHELL_COMMON}"/util/*.sh "$fx/util/"
    printf 'export DOTFILES_UV_EXTRA_INDEX_URL="%s"\n' "$URL" >"$fx/env/internal.local.sh"
    printf 'internal\n' >"$HOME/.dotfiles-setup-mode"
    for sh in "bash --noprofile --norc" "zsh -f"; do
        command -v "${sh%% *}" >/dev/null || continue
        # shellcheck disable=SC2086  # shell + flags
        run env -u DOTFILES_SKIP_LOCAL_ENV DOTFILES_FORCE_INIT=1 SHELL_COMMON="$fx" $sh -c "
            . '$fx/util/safe_source.sh'; . '$fx/util/loader.sh'
            load_category env
            printf '%s|%s' \"\$UV_EXTRA_INDEX_URL\" \"\$UV_SYSTEM_CERTS\""
        assert_success
        assert_output "$URL|1"
    done
}

@test "uv.sh: non-interactive source without FORCE_INIT is a no-op" {
    run env -u DOTFILES_FORCE_INIT DOTFILES_SETUP_MODE=internal \
        bash -c ". '${SHELL_COMMON}/env/uv.sh'; printf '%s' \"\${UV_SYSTEM_CERTS-unset}\""
    assert_success
    assert_output "unset"
}

# uv 0.14 ignores UV_NATIVE_TLS, uv < 0.11 ignores UV_SYSTEM_CERTS (#2687).
@test "uv.sh: internal exports both TLS variables, other modes neither" {
    local mode set
    _tls() {
        run env DOTFILES_FORCE_INIT=1 "$@" \
            bash -c ". '${SHELL_COMMON}/env/uv.sh'; env | grep -E '^UV_(NATIVE_TLS|SYSTEM_CERTS)=' | sort"
    }
    _tls DOTFILES_SETUP_MODE=internal
    assert_output "UV_NATIVE_TLS=1
UV_SYSTEM_CERTS=1"
    for set in UV_NATIVE_TLS=true UV_SYSTEM_CERTS=true; do
        _tls DOTFILES_SETUP_MODE=internal "$set"
        assert_output "UV_NATIVE_TLS=true
UV_SYSTEM_CERTS=true"
    done
    for mode in external public ""; do
        _tls DOTFILES_SETUP_MODE="$mode"
        assert_output ""
        _tls DOTFILES_SETUP_MODE="$mode" UV_NATIVE_TLS=true # the user's own value: kept, not copied
        assert_output "UV_NATIVE_TLS=true"
    done
}
