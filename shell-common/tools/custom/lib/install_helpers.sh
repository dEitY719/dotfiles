#!/bin/sh
# shell-common/tools/custom/lib/install_helpers.sh
# Remote-installer, package-manager and post-install verification helpers for
# install*.sh (issues #1801, #2145). Sourced by ../install*.sh after init.sh.
#
# run_remote_installer / verify_installed_binary print nothing, so they stay
# usable without ux_lib. run_remote_installer_keep_rc needs ux_warning (ux_lib).
# pkg_install reports through ux_info / ux_error, which
# init.sh always provides (ux_lib, or its own fallback) -- even under
# DOTFILES_TEST_MODE=1 since #2144.

# run_remote_installer <url> [installer-args...]
# Download to a temp file first: `curl | sh` reports success on a failed
# download because the shell just reads empty input. Env for the installer is
# passed as a call prefix (UV_NO_MODIFY_PATH=1 run_remote_installer ...).
# bash, not sh: claude's install.sh uses the bash =~ test; the POSIX ones run too.
run_remote_installer() (
    local url="$1" installer rc=0
    shift
    installer=$(mktemp) || return 1
    trap 'rm -f -- "$installer"' EXIT
    trap 'exit 130' INT TERM
    if ! curl -fsSL "$url" -o "$installer"; then
        return 1
    fi
    bash "$installer" "$@" || rc=$?
    return "$rc"
)

# run_remote_installer_keep_rc <url> [installer-args...]
# For an installer that appends to shell rc files with no opt-out (#2340). Ours
# are symlinks into this repo, so the append lands on tracked files, and nothing
# needs it: shell-common/env/path.sh owns PATH. Snapshot the symlinked rc files,
# then take a pure append back off, also after a failure or an interrupt. Any
# other change is somebody's real edit (a pull during a long install): warn only.
# Content rather than git state (cf. install_agy.sh): a target with uncommitted
# edits still gets reverted, without running git in the main checkout.
# The rc list covers every POSIX rc file the Hermes installer writes.
run_remote_installer_keep_rc() (
    local snapshot rc
    snapshot=$(mktemp -d) || {
        ux_warning "cannot snapshot rc files; installer not run"
        return 1
    }
    trap '_restore_rc_files "$snapshot"' EXIT
    trap 'exit 130' INT TERM
    for rc in .bashrc .bash_profile .bash_login .profile .zshrc .zprofile; do
        if [ -L "$HOME/$rc" ] && [ -f "$HOME/$rc" ] && ! cp "$HOME/$rc" "$snapshot/$rc"; then
            rm -f -- "$snapshot/$rc" # a partial copy must never be restored
            ux_warning "cannot snapshot ~/$rc; installer not run"
            return 1
        fi
    done
    run_remote_installer "$@"
)

_restore_rc_files() {
    local snapshot="$1" rc size added keep=""
    for rc in .bashrc .bash_profile .bash_login .profile .zshrc .zprofile; do
        [ -f "$snapshot/$rc" ] || continue
        cmp -s "$snapshot/$rc" "$HOME/$rc" && continue
        size=$(wc -c <"$snapshot/$rc")
        if head -c "$((size))" "$HOME/$rc" | cmp -s - "$snapshot/$rc"; then
            # Print what goes: another writer's append looks the same as the installer's.
            added=$(tail -c "+$((size + 1))" "$HOME/$rc")
            # `>` writes through the symlink; cp/mv could replace it.
            if cat "$snapshot/$rc" >"$HOME/$rc"; then
                ux_warning "reverted the installer's edit to ~/$rc (symlinked rc file; PATH is managed by shell-common/env/path.sh)"
                ux_info "removed from ~/$rc: $added"
            else
                # A partial write truncates the target: this is then the only copy.
                keep=1
                ux_warning "could not revert the installer's edit to ~/$rc; original saved in $snapshot/$rc"
            fi
        else
            ux_warning "rc file ~/$rc changed during the install and is not a plain append; left as is, review it"
        fi
    done
    [ -n "$keep" ] || rm -rf -- "$snapshot"
}

# verify_installed_binary <path> [args...]   (default args: --version)
# Succeeds (printing the output) only if the binary actually runs. Takes the
# install location, not `command -v`, so an older copy earlier in PATH can't
# pass for the one just installed.
verify_installed_binary() {
    local bin="$1"
    shift
    if [ -z "$bin" ] || [ ! -x "$bin" ]; then
        return 1
    fi
    [ $# -gt 0 ] || set -- --version
    "$bin" "$@"
}

# pkg_install <manager>=<package>...
#   e.g. pkg_install apt=fd-find yum=fd-find pacman=fd brew=fd
# Installs with the first manager that is both on PATH and given a spec, in
# the order the old per-script branches checked them: apt(-get), yum, dnf,
# pacman, brew. System managers run under sudo unless already root; brew never
# does. Sets PKG_INSTALL_MANAGER to the manager used. No usable manager:
# ux_error + return 2, so a caller can fall back on that alone; otherwise
# returns the install command's status (none of the managers exits 2).
pkg_install() {
    local mgr bin spec pkg names="" sudo=""
    PKG_INSTALL_MANAGER=""
    [ "$(id -u)" -eq 0 ] || sudo=sudo
    for mgr in apt yum dnf pacman brew; do
        pkg=""
        for spec in "$@"; do
            case "$spec" in "$mgr="*) pkg="${spec#*=}" ;; esac
        done
        bin="$mgr"
        [ "$mgr" = apt ] && bin=apt-get
        if [ -z "$pkg" ] || ! command -v "$bin" >/dev/null 2>&1; then
            continue
        fi
        PKG_INSTALL_MANAGER="$mgr"
        ux_info "Installing $pkg via $bin..."
        case "$mgr" in
            apt) $sudo apt-get update -qq && $sudo apt-get install -y "$pkg" ;;
            yum | dnf) $sudo "$bin" install -y "$pkg" ;;
            pacman) $sudo pacman -S --noconfirm "$pkg" ;;
            brew) brew install "$pkg" ;;
        esac
        return
    done
    for spec in "$@"; do names="$names ${spec%%=*}"; done
    ux_error "No supported package manager found (need one of:$names)"
    return 2
}
