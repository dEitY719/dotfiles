#!/bin/bash
# Update the herdr binary using the current setup mode.
set -e

# Reuse the installer mode detection and release URL as the single source.
source "$(dirname "$0")/install_herdr.sh" || exit 1

update_herdr_help() {
    ux_usage "herdr-update" "" "Update herdr for this setup mode"
    ux_bullet "Detach from herdr before updating"
}

update_herdr_release() (
    local tmp current latest version
    if [ "$(uname -s)/$(uname -m)" != "Linux/x86_64" ]; then
        ux_error "release binary is Linux x86_64 only; use brew or mise on this platform"
        return 1
    fi
    current=$(verify_installed_binary "$HERDR_BIN") || { ux_error "Installed herdr cannot run"; return 1; }
    tmp=$(mktemp "${HERDR_BIN}.tmp.XXXXXXXX") || return 1
    trap 'rm -f -- "$tmp"' EXIT
    trap 'exit 130' INT TERM
    if ! curl -fsSL -o "$tmp" "$(herdr_release_url)"; then
        ux_error "herdr release download failed"
        ux_bullet "Proxy blocked? Request a proxy exception via the internal portal"
        return 1
    fi
    chmod 755 "$tmp"
    latest=$(verify_installed_binary "$tmp") || { ux_error "Downloaded herdr cannot run"; return 1; }
    [ -n "$latest" ] || { ux_error "Downloaded herdr returned an empty version"; return 1; }
    if [ "$current" = "$latest" ]; then
        ux_success "herdr already up to date: $current"
        return 0
    fi
    version=${current##* }
    case "$version" in ''|*[!a-zA-Z0-9._+-]*) ux_error "Cannot determine installed herdr version"; return 1 ;; esac
    cp -p -- "$HERDR_BIN" "${HERDR_BIN}.bak-${version}" || return 1
    mv -f -- "$tmp" "$HERDR_BIN" || return 1
    ux_success "herdr updated: $current -> $latest"
)

main() {
    case "${1:-}" in -h|--help) update_herdr_help; return 0 ;; esac
    if [ -n "${HERDR_PANE_ID:-}" ]; then
        ux_error "Detach from the herdr session before updating"
        return 1
    fi
    if [ "$(herdr_install_method "$(herdr_setup_mode)")" = release ]; then
        if [ ! -x "$HERDR_BIN" ]; then
            ux_error "herdr is not installed at $HERDR_BIN; run herdr-install"
            return 1
        fi
        update_herdr_release
    elif command -v herdr >/dev/null 2>&1; then
        herdr update
    elif [ -x "$HERDR_BIN" ]; then
        "$HERDR_BIN" update
    else
        ux_error "herdr is not installed; run herdr-install"
        return 1
    fi
}

if [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then
    main "$@"
fi
