#!/bin/bash

# node/setup.sh: install Node.js through mise when the PC has none (issue #2747)
#
# PURPOSE: Plugin hooks run `node` from non-interactive shells; the mise shims
#          resolve there, nvm does not.
# WHEN TO RUN: Via ./setup-extras.sh (idempotent; safe to re-run)
#
# An existing node (PATH or nvm) is left alone. Never fails the parent setup:
# every problem is a ux_warning + exit 0. No prompt, no sudo.

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHELL_COMMON="${_SCRIPT_DIR}/../shell-common"

source "${SHELL_COMMON}/tools/ux_lib/ux_lib.sh"
# Shims on PATH, so a node that mise installed counts as present.
DOTFILES_FORCE_INIT=1 source "${SHELL_COMMON}/env/mise.sh"

main() {
    local dir bin
    local -a cmd=(use -g node@lts)
    # A mise shim must also run: without a global version it is no node.
    if bin=$(command -v node) && { [[ $bin != */shims/node ]] ||
        (cd "$HOME" && node --version </dev/null) >/dev/null 2>&1; }; then
        ux_info "node already installed; nothing changed"
        return 0
    fi
    for dir in "${NVM_DIR:-$HOME/.nvm}"/versions/node/*/; do
        if [ -d "$dir" ]; then
            ux_warning "node is only under nvm; hooks in non-interactive shells may not find it (to add mise node: cd ~ && mise use -g node@lts)"
            return 0
        fi
    done
    if ! command -v mise >/dev/null 2>&1; then
        ux_warning "mise not found; node not installed (install mise, then: cd ~ && mise use -g node@lts)"
        return 0
    fi
    # From $HOME: in the repo, mise stops at the not yet trusted mise.toml (#2668).
    # A global pin that is not installed yet is the user's: install it, keep it.
    if [ -n "$(cd "$HOME" && mise ls -g node </dev/null 2>/dev/null)" ]; then
        cmd=(install node)
    fi
    if ! (cd "$HOME" && mise "${cmd[@]}" </dev/null); then
        ux_warning "node install failed; check the network/proxy, then: cd ~ && mise ${cmd[*]}"
        return 0
    fi
    ux_success "node installed (mise ${cmd[*]}); restart open shells and Claude Code to pick it up"
}

main "$@"
