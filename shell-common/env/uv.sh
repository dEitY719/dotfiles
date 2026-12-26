#!/bin/sh
# shell-common/env/uv.sh
# uv registry settings, computed from the setup mode on every shell start so
# they cannot drift from it the way a deployed uv.toml link did (#2495).
# internal: native TLS (corporate CA) + the index URL from internal.local.sh
# (loaded before this file: env/*.sh sorts by name). Other modes: PyPI defaults.
# Pre-set UV_* values are kept.

case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac

_uv_mode_lib="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/util/setup_mode_read.sh"
if [ -r "$_uv_mode_lib" ] && . "$_uv_mode_lib" && _dotfiles_setup_mode_is internal; then
    export UV_NATIVE_TLS="${UV_NATIVE_TLS:-1}"
    case "${DOTFILES_UV_EXTRA_INDEX_URL-}" in
        "" | *example.invalid*) ;; # unset or still the template placeholder
        *) export UV_EXTRA_INDEX_URL="${UV_EXTRA_INDEX_URL:-$DOTFILES_UV_EXTRA_INDEX_URL}" ;;
    esac
fi
unset _uv_mode_lib
