#!/bin/sh
# shell-common/env/uv.sh
# uv registry settings, computed from the setup mode on every shell start so
# they cannot drift from it the way a deployed uv.toml link did (#2495).
# internal: OS trust store (corporate CA) + the index URL from internal.local.sh
# (loaded before this file: env/*.sh sorts by name). Other modes: PyPI defaults.
# Pre-set UV_* values are kept; the index exported here is remembered in
# DOTFILES_UV_EXPORTED_INDEX so exec/child shells can drop it again.

case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac

# Drop the inherited index of a previous load: a mode or URL change must win.
if [ -n "${DOTFILES_UV_EXPORTED_INDEX-}" ]; then
    [ "${UV_EXTRA_INDEX_URL-}" != "$DOTFILES_UV_EXPORTED_INDEX" ] || unset UV_EXTRA_INDEX_URL
    unset DOTFILES_UV_EXPORTED_INDEX
fi

_uv_mode_lib="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/util/setup_mode_read.sh"
if [ -r "$_uv_mode_lib" ] && . "$_uv_mode_lib" && _dotfiles_setup_mode_is internal; then
    UV_SYSTEM_CERTS="${UV_SYSTEM_CERTS:-${UV_NATIVE_TLS:-1}}"
    case "${DOTFILES_UV_EXTRA_INDEX_URL-}" in
        "" | *example.invalid*) ;; # unset or still the template placeholder
        *)
            if [ -z "${UV_EXTRA_INDEX_URL-}" ]; then
                export UV_EXTRA_INDEX_URL="$DOTFILES_UV_EXTRA_INDEX_URL"
                export DOTFILES_UV_EXPORTED_INDEX="$DOTFILES_UV_EXTRA_INDEX_URL"
            fi
            ;;
    esac
fi
unset _uv_mode_lib

# uv >= 0.14 ignores UV_NATIVE_TLS, uv < 0.11 ignores UV_SYSTEM_CERTS (#2687): mirror
# them in every mode, security.local.sh on an external PC sets only the old name.
if [ -n "${UV_SYSTEM_CERTS:-${UV_NATIVE_TLS-}}" ]; then
    export UV_SYSTEM_CERTS="${UV_SYSTEM_CERTS:-$UV_NATIVE_TLS}"
    export UV_NATIVE_TLS="${UV_NATIVE_TLS:-$UV_SYSTEM_CERTS}"
fi
