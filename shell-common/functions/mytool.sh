#!/bin/sh
# shell-common/functions/mytool.sh
# MyTool - Personal Utility Functions (POSIX-compatible)
# Shared between bash and zsh

# 하드웨어 정보 표시 함수

case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac

get_hw_info() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/get_hw_info.sh"
    if [ ! -f "$script" ]; then
        ux_error "Hardware info script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# 소스 번들링 함수
srcpack() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/srcpack.py"
    if [ ! -f "$script" ]; then
        ux_error "srcpack script not found: $script"
        return 2
    fi
    python "$script" "$@"
}

# Powerlevel10k 설치 함수
install_p10k() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_p10k.sh"
    if [ ! -f "$script" ]; then
        ux_error "install-p10k script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# fzf (fuzzy finder) 설치 함수
install_fzf() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_fzf.sh"
    if [ ! -f "$script" ]; then
        ux_error "install-fzf script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# fasd (fast access to directories/files) 설치 함수
install_fasd() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_fasd.sh"
    if [ ! -f "$script" ]; then
        ux_error "install-fasd script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# ripgrep (fast text search) 설치 함수
install_ripgrep() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_ripgrep.sh"
    if [ ! -f "$script" ]; then
        ux_error "install-ripgrep script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# fd (fast file finder) 설치 함수
install_fd() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_fd.sh"
    if [ ! -f "$script" ]; then
        ux_error "install-fd script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# bat (cat with syntax highlighting) 설치 함수
install_bat() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_bat.sh"
    if [ ! -f "$script" ]; then
        ux_error "install-bat script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# pet (command snippet manager) 설치 함수
install_pet() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_pet.sh"
    if [ ! -f "$script" ]; then
        ux_error "install-pet script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# zsh-autosuggestions (command history suggestions) 설치 함수
install_zsh_autosuggestions() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_zsh_autosuggestions.sh"
    if [ ! -f "$script" ]; then
        ux_error "install-zsh-autosuggestions script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# herdr (terminal workspace manager) 설치 함수
install_herdr() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_herdr.sh"
    if [ ! -f "$script" ]; then
        ux_error "install-herdr script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

update_herdr() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/update_herdr.sh"
    if [ ! -f "$script" ]; then
        ux_error "herdr-update script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

uninstall_herdr() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/uninstall_herdr.sh"
    if [ ! -f "$script" ]; then
        ux_error "herdr-uninstall script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# sops + age (secret encryption) 설치 함수
install_sops_age() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local script="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_sops_age.sh"
    if [ ! -f "$script" ]; then
        ux_error "install-sops-age script not found: $script"
        return 2
    fi
    bash "$script" "$@"
}

# Dash-form aliases (command-design-pattern.md R1: user-facing = dash-form).
# `srcpack` has no underscore, so it is already the dash-form entry point.
alias get-hw-info='get_hw_info'
alias install-p10k='install_p10k'
alias install-fzf='install_fzf'
alias install-fasd='install_fasd'
alias install-ripgrep='install_ripgrep'
alias install-fd='install_fd'
alias install-bat='install_bat'
alias install-pet='install_pet'
alias install-herdr='install_herdr'
alias herdr-install='install_herdr'
alias herdr-update='update_herdr'
alias herdr-uninstall='uninstall_herdr'
alias install-sops-age='install_sops_age'
alias install-zsh-autosuggestions='install_zsh_autosuggestions'

# Help registry (#2135): skipped when sourced without util/help_registry.sh.
command -v _register_help >/dev/null 2>&1 || return 0
_register_func srcpack "Pack source files for sharing"
