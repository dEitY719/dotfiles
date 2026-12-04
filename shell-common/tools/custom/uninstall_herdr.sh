#!/bin/bash
# Remove the managed herdr binary and its backups, retaining user data.
set -e
source "$(dirname "$0")/init.sh" || exit 1
. "$(dirname "$0")/lib/install_helpers.sh" || exit 1
. "$(dirname "$0")/../../util/setup_mode_read.sh" || exit 1

main() {
    case "${1:-}" in
        -h|--help) ux_usage "herdr-uninstall" "" "Remove herdr binary and backups"; return 0 ;;
        "") ;;
        *) ux_error "Unknown option: $1"; return 1 ;;
    esac
    local bin="${HOME}/.local/bin/herdr" backup found=0
    [ ! -e "$bin" ] && [ ! -L "$bin" ] || found=1
    for backup in "${bin}".bak-*; do
        [ -e "$backup" ] || [ -L "$backup" ] || continue
        found=1
    done
    if [ "$found" = 0 ]; then
        ux_info "herdr is not installed; run herdr-install"
        return 1
    fi
    rm -f -- "$bin" "${bin}".bak-*
    ux_success "Removed herdr binary and backups"
    ux_info "Config retained: ${XDG_CONFIG_HOME:-$HOME/.config}/herdr/config.toml"
    ux_info "Plugins retained: ${XDG_CONFIG_HOME:-$HOME/.config}/herdr/plugins"
}

if [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then
    main "$@"
fi
