#!/bin/sh
case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac
# shell-common/functions/zsh_autosuggestions.sh
# zsh-autosuggestions helper functions and documentation
# ZSH only plugin - provides intelligent command suggestions
# Shared between bash and zsh

# ═══════════════════════════════════════════════════════════════
# Load UX Library (if not already loaded)
# ═══════════════════════════════════════════════════════════════

if ! type ux_header >/dev/null 2>&1; then
    SHELL_COMMON="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}"
    # shellcheck source=/dev/null
    . "${SHELL_COMMON}/tools/ux_lib/ux_lib.sh" 2>/dev/null || true
fi

# ═══════════════════════════════════════════════════════════════
# zsh-autosuggestions Help and Documentation
# ═══════════════════════════════════════════════════════════════

# SSOT helpers for zsh-autosuggestions-help
_zsh_autosuggestions_help_summary() {
    ux_info "Usage: zsh-autosuggestions-help [section|--list|--all]"
    ux_bullet "sections"
    ux_bullet_sub "about: what is zsh-autosuggestions"
    ux_bullet_sub "keys: Right | End | Ctrl+F | Alt+F"
    ux_bullet_sub "how: how the suggestions work"
    ux_bullet_sub "example: example usage"
    ux_bullet_sub "env: ZSH_AUTOSUGGEST_* variables"
    ux_bullet_sub "strategies: history | completion | match_prev_cmd"
    ux_bullet_sub "customize: ~/.zshrc.local snippets"
    ux_bullet_sub "status: installation status"
    ux_bullet_sub "details: zsh-autosuggestions-help <section>"
}

_zsh_autosuggestions_help_list_sections() {
    ux_bullet "sections"
    ux_bullet_sub "about"
    ux_bullet_sub "keys"
    ux_bullet_sub "how"
    ux_bullet_sub "example"
    ux_bullet_sub "env"
    ux_bullet_sub "strategies"
    ux_bullet_sub "customize"
    ux_bullet_sub "status"
}

_zsh_autosuggestions_help_rows_about() {
    ux_info "Auto-suggests commands as you type, based on your history."
    ux_info "Press Right Arrow or End to accept the suggestion."
}

_zsh_autosuggestions_help_rows_keys() {
    ux_table_header "Key" "Action"
    ux_table_row "Right / End / Ctrl+F / Ctrl+E" "Accept suggestion"
    ux_table_row "Alt+F" "Accept next word of suggestion"
    ux_table_row "Up/Down Arrow" "Navigate history (overrides suggestions)"
}

_zsh_autosuggestions_help_rows_how() {
    ux_bullet "As you type, suggestions appear in gray text"
    ux_bullet "Suggestions are based on command history"
    ux_bullet "Press Right Arrow (or configured key) to accept"
    ux_bullet "Keep typing to ignore the suggestion"
}

_zsh_autosuggestions_help_rows_example() {
    ux_info "Type 'work' and zsh will suggest:"
    ux_bullet "work-log list help"
    ux_bullet "work-log add SWINNOTEAM-906 -t coordination..."
    ux_bullet "work-help"
    ux_info "Press Right Arrow to accept any suggestion"
}

_zsh_autosuggestions_help_rows_env() {
    ux_table_header "Variable" "Description" "Default"
    ux_table_row "ZSH_AUTOSUGGEST_STRATEGY" "Suggestion matching strategy" "history"
    ux_table_row "ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE" "Max command length to suggest" "unbounded"
    ux_table_row "ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE" "Suggestion text color" "fg=8"
}

_zsh_autosuggestions_help_rows_strategies() {
    ux_bullet "history - Suggest from command history"
    ux_bullet "completion - Suggest from completion"
    ux_bullet "match_prev_cmd - Suggest matching previous command"
}

_zsh_autosuggestions_help_rows_customize() {
    ux_info "Add to ~/.zshrc.local, then run: exec zsh"
    echo "  # Accept suggestion with Tab key (replaces Tab completion)"
    # printf, not echo: `\t` must stay a literal two-character sequence for the
    # user to paste into ~/.zshrc.local (zsh's echo would expand it to a real tab).
    printf '%s\n' "  bindkey '\\t' autosuggest-accept"
    echo "  # Change suggestion highlight color"
    echo "  export ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=10'"
    echo "  # Use history strategy only"
    echo "  export ZSH_AUTOSUGGEST_STRATEGY=(history)"
}

_zsh_autosuggestions_help_rows_status() {
    local omz_plugin="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/plugins/zsh-autosuggestions"
    local system_plugin="/usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
    local pacman_plugin="/usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh"
    local brew_plugin="${HOMEBREW_PREFIX-}/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
    local clone_plugin="$HOME/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh"
    local location="" source_line=""

    if [ -f "$HOME/.oh-my-zsh/oh-my-zsh.sh" ] && [ -d "$omz_plugin" ]; then
        location="$omz_plugin"
    # DOTFILES_HELP_STATIC: generated docs must not depend on this PC's packages.
    elif [ -z "${DOTFILES_HELP_STATIC-}" ] && [ -f "$system_plugin" ]; then
        location="$system_plugin"
    elif [ -z "${DOTFILES_HELP_STATIC-}" ] && [ -f "$pacman_plugin" ]; then
        location="$pacman_plugin"
        source_line="source $location"
    elif [ -z "${DOTFILES_HELP_STATIC-}" ] && [ -n "${HOMEBREW_PREFIX-}" ] && [ -f "$brew_plugin" ]; then
        location="$brew_plugin"
        source_line="source $location"
    elif [ -f "$clone_plugin" ]; then
        location="$clone_plugin"
        source_line="source $location"
    fi

    if [ -n "$location" ]; then
        ux_success "zsh-autosuggestions is installed"
        ux_bullet "Location: $location"
        # zsh/zshrc loads only the Oh My Zsh plugin and the /usr/share package.
        if [ -n "$source_line" ]; then
            ux_bullet "Not loaded automatically. Add to ~/.zshrc.local: $source_line"
        fi
    else
        ux_warning "zsh-autosuggestions is not installed"
        ux_bullet "Run: install-zsh-autosuggestions"
    fi
}

_zsh_autosuggestions_help_render_section() {
    ux_section "$1"
    "$2"
}

_zsh_autosuggestions_help_section_rows() {
    case "$1" in
        about|what)
            _zsh_autosuggestions_help_rows_about
            ;;
        keys|key|bindings|binding)
            _zsh_autosuggestions_help_rows_keys
            ;;
        how|how-it-works)
            _zsh_autosuggestions_help_rows_how
            ;;
        example|examples)
            _zsh_autosuggestions_help_rows_example
            ;;
        env|environment|vars)
            _zsh_autosuggestions_help_rows_env
            ;;
        strategies|strategy)
            _zsh_autosuggestions_help_rows_strategies
            ;;
        customize|custom|config)
            _zsh_autosuggestions_help_rows_customize
            ;;
        status|install)
            _zsh_autosuggestions_help_rows_status
            ;;
        *)
            ux_error "Unknown zsh-autosuggestions-help section: $1"
            ux_info "Try: zsh-autosuggestions-help --list"
            return 1
            ;;
    esac
}

_zsh_autosuggestions_help_full() {
    ux_header "zsh-autosuggestions - Command History Suggestions"
    _zsh_autosuggestions_help_render_section "What is zsh-autosuggestions?" _zsh_autosuggestions_help_rows_about
    _zsh_autosuggestions_help_render_section "Key Bindings" _zsh_autosuggestions_help_rows_keys
    _zsh_autosuggestions_help_render_section "How It Works" _zsh_autosuggestions_help_rows_how
    _zsh_autosuggestions_help_render_section "Example Usage" _zsh_autosuggestions_help_rows_example
    _zsh_autosuggestions_help_render_section "Environment Variables" _zsh_autosuggestions_help_rows_env
    _zsh_autosuggestions_help_render_section "Strategies" _zsh_autosuggestions_help_rows_strategies
    _zsh_autosuggestions_help_render_section "Customization Example" _zsh_autosuggestions_help_rows_customize
    _zsh_autosuggestions_help_render_section "Installation Status" _zsh_autosuggestions_help_rows_status
}

# Display zsh-autosuggestions help and usage
zsh_autosuggestions_help() {
    case "${1:-}" in
        ""|-h|--help|help)
            _zsh_autosuggestions_help_summary
            ;;
        --list|list|section|sections)
            _zsh_autosuggestions_help_list_sections
            ;;
        --all|all)
            _zsh_autosuggestions_help_full
            ;;
        *)
            _zsh_autosuggestions_help_section_rows "$1"
            ;;
    esac
}

# ═══════════════════════════════════════════════════════════════
# Installation Command (wrapper for mytool.sh function)
# ═══════════════════════════════════════════════════════════════

# Display installation helper
zsh_autosuggestions_install_help() {
    ux_header "zsh-autosuggestions Installation"
    ux_info "Installing command history suggestions for zsh"
    ux_section "Installation"
    ux_bullet "Run: install-zsh-autosuggestions"
    ux_bullet "Installs the system package (apt, pacman or brew)"
    ux_bullet "No package manager with the package: git clone from GitHub"
    ux_section "After Installation"
    ux_bullet "Your rc files are never edited"
    ux_bullet "Oh My Zsh plugin or /usr/share/zsh-autosuggestions package: loads automatically. Run: exec zsh"
    ux_bullet "Installed anywhere else: add the source line the installer prints to ~/.zshrc.local"
}

# ═══════════════════════════════════════════════════════════════
# Naming Convention: Support both dash and underscore
# ═══════════════════════════════════════════════════════════════

alias zsh-autosuggestions-help='zsh_autosuggestions_help'

# Help registry (#2135): skipped when sourced without util/help_registry.sh.
command -v _register_help >/dev/null 2>&1 || return 0
_register_help zsh_autosuggestions_help "[CLI] zsh-autosuggestions plugin" cli
_register_help zsh_autosuggestions_install_help "[CLI] zsh-autosuggestions installer"
