#!/bin/sh
# shellcheck shell=bash
# shell-common/tools/integrations/git.sh
# Git helper functions shared by bash and zsh, then the bash-only prompt block.
# zsh/app/git.zsh defines no git aliases or functions, so nothing here
# duplicates it (#2148); zsh prompt comes from oh-my-zsh/p10k instead.

case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac

# ============================================================
# SHARED FUNCTIONS (bash + zsh)
# ============================================================

# A same-named alias (oh-my-zsh git plugin: gf, gupa, ...) would make zsh
# expand it inside `name() {` and abort the rest of this file, so drop any
# alias for every function defined below first.
unalias gf git_rm_cached gupa gupdel glub gset git_lfs_install git_lfs_track 2>/dev/null || true
gf() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    case "${1:-}" in -h | --help) git_help sync; return 0 ;; esac
    local remote="${1:-origin}"
    case "$remote" in
    u | upstream-shorthand)
        remote="upstream"
        ;;
    esac
    ux_info "Fetching from '$remote' with prune..."
    git fetch "$remote" -p
}

git_rm_cached() {
    case "${1:-}" in -h | --help) git_help basic; return 0 ;; esac
    if [ $# -eq 0 ]; then
        ux_usage "grmc" "<file> [file2] ..." "Remove files from staging (keep in filesystem)"
        ux_bullet "grmc file.txt"
        ux_bullet "grmc file1.txt file2.txt"
        return 1
    fi

    for file in "$@"; do
        if git rm --cached "$file"; then
            ux_success "Removed from staging: $file"
        else
            ux_error "Failed to remove: $file"
            return 1
        fi
    done
}

gupa() {
    case "${1:-}" in -h | --help) git_help upstream; return 0 ;; esac
    if [ $# -eq 0 ]; then
        ux_usage "gupa" "<git-repo-url>" "Add upstream remote repository"
        ux_bullet "gupa https://github.com/original-owner/repo.git"
        return 1
    fi
    git remote add upstream "$1"
    ux_success "Upstream remote added: $1"
    git remote -v
}

gupdel() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    case "${1:-}" in -h | --help) git_help upstream; return 0 ;; esac
    if [ $# -eq 0 ]; then
        ux_usage "gupdel" "<remote-name>" "Delete a git remote"
        ux_bullet "gupdel upstream"
        ux_info ""
        ux_section "Registered remotes"
        git remote -v
        return 1
    fi

    local remote="$1"
    if git remote remove "$remote" 2>/dev/null; then
        ux_success "Remote deleted: $remote"
        git remote -v
    else
        ux_error "Remote not found: $remote"
        return 1
    fi
}

# Cherry-pick family (gcp / gcp_theirs / gcp_ours / gcp_author) moved to
# shell-common/functions/gcp.sh under the Type 2A dispatcher. See
# docs/.ssot/command-design-pattern.md §4 and issue #697. Loading these here
# would shadow the dispatcher (integrations/ is sourced after functions/).

glub() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    case "${1:-}" in -h | --help) git_help upstream; return 0 ;; esac
    local branch="${1:-main}"
    git log --oneline -n 20 "upstream/$branch"
}

alias gset-main='git branch --set-upstream-to=origin/main main'
alias gset-dev='git branch --set-upstream-to=origin/dev dev'

gset() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    case "${1:-}" in -h | --help) git_help branch; return 0 ;; esac
    local branch="${1:-$(git symbolic-ref --short HEAD)}"
    git branch --set-upstream-to=origin/"$branch" "$branch"
}

git_lfs_install() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    case "${1:-}" in -h | --help) git_help lfs; return 0 ;; esac
    local script_path
    script_path="${SHELL_COMMON:-${DOTFILES_ROOT:-$HOME/dotfiles}/shell-common}/tools/custom/install_git_lfs.sh"

    if [ ! -f "$script_path" ]; then
        ux_error "install_git_lfs.sh not found: $script_path"
        return 1
    fi

    bash "$script_path" "$@"
}

git_lfs_track() {
    case "${1:-}" in -h | --help) git_help lfs; return 0 ;; esac
    if [ $# -eq 0 ]; then
        ux_usage "git_lfs_track" "<pattern...>" "Track file patterns with Git LFS"
        ux_bullet "git_lfs_track \"*.zip\" \"*.sql\" \"*.tar.gz\""
        return 1
    fi

    for pattern in "$@"; do
        git lfs track "$pattern"
        ux_success "Added $pattern to .gitattributes"
    done

    ux_warning "Remember to commit the .gitattributes file!"
}

alias glfs='git_lfs_track'
alias git-lfs-install='git_lfs_install'

# ============================================================
# BASH-ONLY: everything below needs bash (PS1 escapes, PROMPT_COMMAND,
# ${var//} prompt helpers) or would clobber an oh-my-zsh git alias.
# ============================================================
[ -n "${BASH_VERSION-}" ] || return 0

# gsw stays bash-only: oh-my-zsh's git plugin (zsh/zshrc plugins=(git)) owns
# gsw='git switch' in zsh, and this remote-tracking variant would replace it.
gsw() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    case "${1:-}" in -h | --help) git_help sync; return 0 ;; esac
    local remote_branch="$1"
    local local_branch="${remote_branch#*/}"
    git switch -c "$local_branch" "$remote_branch"
}

# ============================================================
# BASH-SPECIFIC HELPERS
# ============================================================

# Path abbreviation using bash builtins (no external forks).
# Truncates to last 3 directory components when deeper.
_short_pwd() {
    local full_path
    full_path="$PWD"

    # Abbreviate home directory (~)
    case "$full_path" in
        "$HOME"/*)
            full_path="~${full_path#"$HOME"}"
            ;;
        "$HOME")
            echo "~"
            return
            ;;
    esac

    # Count slashes using parameter expansion (no awk fork)
    local stripped="${full_path//[!\/]/}"
    local level_count=${#stripped}

    if [ "$level_count" -gt 3 ]; then
        # Extract last 3 path components using parameter expansion
        local tmp="${full_path%/*}"    # remove last component
        tmp="${tmp%/*}"                # remove second-to-last
        tmp="${full_path#"$tmp"/}"     # keep everything after
        echo ".../$tmp"
    else
        echo "$full_path"
    fi
}

# Render active Python virtual environment for bash prompt.
_prompt_virtualenv() {
    [ -n "${VIRTUAL_ENV:-}" ] || return 0

    local venv_prompt="${VIRTUAL_ENV_PROMPT:-}"
    if [ -n "$venv_prompt" ]; then
        # activate scripts often set a trailing space in VIRTUAL_ENV_PROMPT.
        venv_prompt="${venv_prompt% }"
        case "$venv_prompt" in
            \(*\))
                printf '%s ' "$venv_prompt"
                ;;
            *)
                printf '(%s) ' "$venv_prompt"
                ;;
        esac
        return 0
    fi

    local venv_name="${VIRTUAL_ENV##*/}"
    [ -n "$venv_name" ] && printf '(%s) ' "$venv_name"
}

# Git prompt setup (PS1 only for bash, zsh uses oh-my-zsh themes)
if [ -f /usr/share/git-core/contrib/completion/git-prompt.sh ]; then
    # shellcheck source=/usr/share/git-core/contrib/completion/git-prompt.sh
    . /usr/share/git-core/contrib/completion/git-prompt.sh
else
    __git_ps1() {
        local branch
        branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null)
        if [ -n "$branch" ]; then
            local fmt="${1:-%s}"
            local suffix="${2-}"
            fmt="${fmt//%s/$branch}"
            printf "%s%s" "$fmt" "$suffix"
        fi
    }
fi

# Cache _short_pwd once per prompt, then reference cached value in PS1.
# This avoids calling _short_pwd twice (title + visible prompt).
_update_prompt_cache() {
    _CACHED_SHORT_PWD=$(_short_pwd)
}

PS1="\[\e]0;\u@\h: \${_CACHED_SHORT_PWD}\a\]\[\e[35m\]\$(_prompt_virtualenv)\[\e[32m\]\u@\h:\[\e[33m\]\${_CACHED_SHORT_PWD}\[\e[36m\]\$(__git_ps1 '(%s)' '')\[\e[0m\]\$ "

if [[ "${PROMPT_COMMAND-}" != *"_update_prompt_cache"* ]]; then
    if [ -n "${PROMPT_COMMAND-}" ]; then
        PROMPT_COMMAND="_update_prompt_cache;${PROMPT_COMMAND}"
    else
        PROMPT_COMMAND="_update_prompt_cache"
    fi
fi
