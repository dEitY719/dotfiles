#!/bin/bash
# mytool/install_p10k.sh
# Install and configure powerlevel10k theme for zsh

set -e

# Initialize common tools environment
source "$(dirname "$0")/init.sh" || exit 1

# Check dependencies
_check_dependencies() {
    if ! command -v git &>/dev/null; then
        ux_error "git is not installed."
        return 1
    fi

    if [ ! -f "${HOME}/.oh-my-zsh/oh-my-zsh.sh" ]; then
        ux_error "oh-my-zsh is not installed."
        ux_info "Install with: ${UX_BOLD}install-zsh${UX_RESET}"
        return 1
    fi

    return 0
}

# Check if powerlevel10k is already installed
_check_installed() {
    if [ -d "${HOME}/.oh-my-zsh/custom/themes/powerlevel10k" ]; then
        ux_warning "powerlevel10k is already installed."
        return 0
    fi
    return 1
}

# Install powerlevel10k
_install_powerlevel10k() {
    ux_info "Cloning powerlevel10k repository..."

    mkdir -p "${HOME}/.oh-my-zsh/custom/themes"

    git clone --depth=1 https://github.com/romkatv/powerlevel10k.git \
        "${HOME}/.oh-my-zsh/custom/themes/powerlevel10k"

    ux_success "powerlevel10k installed successfully."
}

# List available Nerd Fonts
_list_nerd_fonts() {
    ux_section "Available Nerd Fonts"
    ux_numbered 1 "FiraCode Nerd Font"
    ux_numbered 2 "Meslo LG Nerd Font (powerlevel10k default) ⭐ RECOMMENDED"
    ux_numbered 3 "JetBrains Mono Nerd Font"
    ux_numbered 4 "Ubuntu Mono Nerd Font"
    ux_numbered 5 "Hack Nerd Font"
    ux_numbered 6 "Skip Nerd Font installation"
    echo ""
}

# Download and install Nerd Font
_install_nerd_font() {
    local font_name="$1"
    local font_url="$2"
    local fonts_dir="${HOME}/.local/share/fonts"

    mkdir -p "$fonts_dir"

    ux_info "Downloading ${font_name}..."

    # Create temporary directory
    local temp_dir
    temp_dir=$(mktemp -d)
    # shellcheck disable=SC2064  # reason: temp_dir is function-local, so it must expand at trap-set time
    trap "rm -rf $temp_dir" EXIT

    # Download font zip
    if ! wget -q -O "${temp_dir}/font.zip" "$font_url"; then
        ux_error "Failed to download ${font_name}."
        return 1
    fi

    ux_info "Extracting font files..."
    unzip -q -o "${temp_dir}/font.zip" -d "$fonts_dir"

    # Update font cache
    if command -v fc-cache &>/dev/null; then
        ux_info "Updating font cache..."
        fc-cache -fv "$fonts_dir" > /dev/null 2>&1
    fi

    ux_success "${font_name} installed to ${fonts_dir}"
}

# Prompt user for font selection
_select_nerd_font() {
    _list_nerd_fonts

    read -r -p "Select font to install (1-6) [default: 2 - Meslo LG]: " font_choice
    font_choice="${font_choice:-2}"  # Default to Meslo LG (option 2)

    case "$font_choice" in
        1)
            _install_nerd_font "FiraCode Nerd Font" \
                "https://github.com/ryanoasis/nerd-fonts/releases/download/v3.2.1/FiraCode.zip"
            ;;
        2)
            _install_nerd_font "Meslo LG Nerd Font" \
                "https://github.com/ryanoasis/nerd-fonts/releases/download/v3.2.1/Meslo.zip"
            ;;
        3)
            _install_nerd_font "JetBrains Mono Nerd Font" \
                "https://github.com/ryanoasis/nerd-fonts/releases/download/v3.2.1/JetBrainsMono.zip"
            ;;
        4)
            _install_nerd_font "Ubuntu Mono Nerd Font" \
                "https://github.com/ryanoasis/nerd-fonts/releases/download/v3.2.1/UbuntuMono.zip"
            ;;
        5)
            _install_nerd_font "Hack Nerd Font" \
                "https://github.com/ryanoasis/nerd-fonts/releases/download/v3.2.1/Hack.zip"
            ;;
        6)
            ux_info "Skipping Nerd Font installation."
            ;;
        *)
            ux_error "Invalid selection."
            return 1
            ;;
    esac
}

# Check if wget and unzip are available for font download
_check_font_dependencies() {
    local missing_deps=()

    if ! command -v wget &>/dev/null; then
        missing_deps+=("wget")
    fi

    if ! command -v unzip &>/dev/null; then
        missing_deps+=("unzip")
    fi

    if [ ${#missing_deps[@]} -gt 0 ]; then
        ux_warning "Missing dependencies: ${missing_deps[*]}"
        ux_info "Install with: ${UX_BOLD}sudo apt-get install ${missing_deps[*]}${UX_RESET}"
        return 1
    fi

    return 0
}

# Usage text for -h/--help (#2265): no install, no external tool call.
install_p10k_help() {
    ux_usage "install-p10k" "" "Clone the powerlevel10k zsh theme into ~/.oh-my-zsh/custom/themes"
}

# Main installation flow
install-p10k() {
    case "${1:-}" in
        -h | --help) install_p10k_help; return 0 ;;
        # An unknown option must not fall through to a privileged install.
        -*) ux_error "unknown option: $1"; install_p10k_help; return 2 ;;
    esac
    ux_info "Installing powerlevel10k..."

    if ! _check_dependencies; then
        return 1
    fi

    if _check_installed; then
        ux_info "Updating powerlevel10k to latest version..."
        git -C "${HOME}/.oh-my-zsh/custom/themes/powerlevel10k" pull
        ux_success "powerlevel10k updated successfully."
    else
        _install_powerlevel10k
    fi

    # ZSH_THEME is set in zsh/zshrc; ~/.zshrc is a symlink to it, and
    # `sed -i` on the link would replace it with a plain file (#1802).

    # Offer to install Nerd Font
    ux_info ""
    if ux_confirm "Install a Nerd Font for better visual appearance?" "y"; then
        if _check_font_dependencies; then
            _select_nerd_font
        else
            ux_warning "Cannot install Nerd Font without required dependencies."
            ux_info "You can manually download fonts from: https://www.nerdfonts.com"
        fi
    fi

    ux_info ""
    ux_success "powerlevel10k installation complete!"
    ux_info "Restart your shell or run: ${UX_BOLD}exec zsh${UX_RESET}"
    ux_info ""
    ux_info "After restarting zsh, you may see a configuration wizard."
    ux_info "Follow the prompts to configure powerlevel10k to your preference."
}

# Run installation if script is executed directly
if [ "${BASH_SOURCE[0]}" = "$0" ] || [ -z "${BASH_SOURCE[0]}" ]; then
    install-p10k "$@"
fi
