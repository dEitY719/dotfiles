#!/bin/bash
# mytool/install_zsh_autosuggestions.sh
# Install and configure zsh-autosuggestions

set -e

# Initialize common tools environment
source "$(dirname "$0")/init.sh" || exit 1
. "$(dirname "$0")/lib/install_helpers.sh" || exit 1

# Check if zsh-autosuggestions is already installed
_check_installed() {
    # Check if installed via package manager
    # dpkg -s, not -l: -l also lists removed packages that left config behind.
    if dpkg -s zsh-autosuggestions 2>/dev/null | grep -q '^Status: .* ok installed$' || \
       rpm -qa | grep -q zsh-autosuggestions 2>/dev/null || \
       pacman -Q zsh-autosuggestions &>/dev/null; then
        ux_warning "zsh-autosuggestions is already installed via package manager."
        return 0
    fi

    # Check if installed via Oh My Zsh
    if [ -f "$HOME/.oh-my-zsh/oh-my-zsh.sh" ] &&
        [ -d "${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/plugins/zsh-autosuggestions" ]; then
        ux_warning "zsh-autosuggestions is already installed via Oh My Zsh."
        return 0
    fi

    # Check if manually installed
    if [ -f "$HOME/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh" ]; then
        ux_warning "zsh-autosuggestions is already installed manually."
        return 0
    fi

    return 1
}

# Install zsh-autosuggestions via system package manager
_install_zsh_autosuggestions() {
    local rc=0
    pkg_install apt=zsh-autosuggestions pacman=zsh-autosuggestions brew=zsh-autosuggestions || rc=$?
    # rc 2 = no usable manager (yum has no package): git method, as before.
    # A real install failure still aborts instead of being masked by git.
    if [ "$rc" -eq 2 ]; then
        ux_info "Installing zsh-autosuggestions via git (no package available)..."
        _install_git_method
        return $?
    fi
    [ "$rc" -eq 0 ] || return "$rc"

    ux_success "zsh-autosuggestions installed successfully."
}

# Install via git (alternative method)
_install_git_method() {
    if ! command -v git &>/dev/null; then
        ux_error "git is required for this installation method"
        return 1
    fi

    # Check if Oh My Zsh is installed
    if [ -f "$HOME/.oh-my-zsh/oh-my-zsh.sh" ]; then
        ux_info "Installing to Oh My Zsh custom plugins..."
        git clone https://github.com/zsh-users/zsh-autosuggestions \
            "${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/plugins/zsh-autosuggestions"
        ux_info "The plugin loads automatically in a new zsh. Run: exec zsh"
    else
        ux_info "Installing to ~/.zsh/zsh-autosuggestions..."
        mkdir -p "$HOME/.zsh"
        git clone https://github.com/zsh-users/zsh-autosuggestions \
            "$HOME/.zsh/zsh-autosuggestions"
        ux_info "Add the following line to ~/.zshrc.local, then run: exec zsh"
        ux_bullet "source ~/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh"
    fi
}

# Display usage examples
_show_usage() {
    ux_section "zsh-autosuggestions Quick Reference"
    ux_info ""
    ux_info "How it works:"
    ux_bullet "Start typing a command - suggestions appear in gray"
    ux_bullet "Press RIGHT ARROW or END to accept suggestion"
    ux_bullet "Press CTRL+F to accept suggestion (alternative)"
    ux_bullet "Press ALT+F to accept first word only"
    ux_info ""
    ux_info "Loading:"
    ux_bullet "Oh My Zsh plugin or /usr/share/zsh-autosuggestions package: automatic. Run: exec zsh"
    ux_bullet "Installed anywhere else: add its source line to ~/.zshrc.local, then run: exec zsh"
    ux_bullet_sub "source ~/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh (manual clone)"
    # shellcheck disable=SC2016 # the user's shell expands it, not this one
    ux_bullet_sub 'source "$(brew --prefix)/share/zsh-autosuggestions/zsh-autosuggestions.zsh" (Homebrew)'
    ux_bullet_sub "source /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh (pacman)"
    ux_info ""
    ux_info "Tips:"
    ux_bullet "Suggestions based on command history"
    ux_bullet "Works with any zsh theme"
    ux_bullet "Combine with zsh-syntax-highlighting for best experience"
    ux_info ""
}

# Usage text for -h/--help (#2265): no install, no external tool call.
install_zsh_autosuggestions_help() {
    ux_usage "install-zsh-autosuggestions" "" "Install zsh-autosuggestions via the system package manager, falling back to git"
}

# Main installation flow
install-zsh-autosuggestions() {
    case "${1:-}" in
        -h | --help) install_zsh_autosuggestions_help; return 0 ;;
        # An unknown option must not fall through to a privileged install.
        -*) ux_error "unknown option: $1"; install_zsh_autosuggestions_help; return 2 ;;
    esac
    ux_header "zsh-autosuggestions Installation"

    # Check if zsh is installed
    if ! command -v zsh &>/dev/null; then
        ux_error "zsh is not installed. Install zsh first:"
        ux_info "  sudo apt-get install zsh  (Ubuntu/Debian)"
        ux_info "  brew install zsh          (macOS)"
        return 1
    fi

    if _check_installed; then
        ux_info "Nothing to install."
        _show_usage
        return 0
    fi

    _install_zsh_autosuggestions

    ux_success "zsh-autosuggestions installation complete!"
    ux_info ""
    _show_usage
}

# Run installation if script is executed directly
if [ "${BASH_SOURCE[0]}" = "$0" ] || [ -z "${BASH_SOURCE[0]}" ]; then
    install-zsh-autosuggestions "$@"
fi
