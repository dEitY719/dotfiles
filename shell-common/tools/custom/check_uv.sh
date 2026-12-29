#!/bin/bash
# shell-common/tools/custom/check_uv.sh
# Comprehensive uv configuration diagnostic script
# Usage: check_uv [config|files|env|connectivity|all]

# Initialize common tools environment (DOTFILES_ROOT/SHELL_COMMON + ux_lib)
. "$(dirname "$0")/init.sh" || exit 1
# shellcheck source=../../util/setup_mode_read.sh
. "${SHELL_COMMON}/util/setup_mode_read.sh" || exit 1

# ============================================================
# Helper functions
# ============================================================

_format_setting() {
    local label="$1"
    local value="${2:-[NOT SET]}"
    printf "  %-35s : %s\n" "$label" "$value"
}

# Read a key from uv.toml (TOML simple key = value parsing)
# uv has no CLI to query config; parse the file directly.
_uv_toml_get() {
    local key="$1"
    local uv_conf="$HOME/.config/uv/uv.toml"
    if [ -f "$uv_conf" ]; then
        # Match 'key = value' lines, strip quotes/brackets
        sed -n "s/^${key}[[:space:]]*=[[:space:]]*//p" "$uv_conf" | sed 's/^"//;s/"$//'
    fi
}

# ============================================================
# Diagnostic functions
# ============================================================

check_uv_config() {
    ux_header "1. UV Configuration"

    ux_section "Version & Location"
    if have_command uv; then
        _format_setting "uv Version" "$(uv --version 2>/dev/null || echo '[ERROR]')"
        _format_setting "uv Location" "$(command -v uv)"
    else
        ux_warning "uv not found in PATH"
        return 1
    fi

    ux_section "User Settings (from ~/.config/uv/uv.toml, if any)"
    local system_certs extra_index
    system_certs="$(_uv_toml_get system-certs)"
    extra_index="$(_uv_toml_get extra-index-url)"
    _format_setting "system-certs" "${system_certs:-[NOT SET]}"
    # uv < 0.11 still reads the old key.
    _format_setting "native-tls" "$(_uv_toml_get native-tls)"
    _format_setting "extra-index-url" "${extra_index:-[NOT SET]}"
    echo ""
}

check_uv_config_files() {
    ux_header "2. UV Configuration Files"

    local uv_conf="$HOME/.config/uv/uv.toml"
    local target
    target="$(readlink "$uv_conf")"

    ux_section "XDG Config Location"
    case "$target" in
        */uv/uv.toml.internal | */uv/uv.toml.internal.local)
            ux_warning "Drift: ~/.config/uv/uv.toml is a leftover dotfiles link → $target"
            ux_bullet "uv settings now come from shell-common/env/uv.sh"
            ux_bullet "Fix: run ./setup.sh (internal PC: set DOTFILES_UV_EXTRA_INDEX_URL first, or a live link stays)"
            echo ""
            return 0
            ;;
    esac

    if [ -f "$uv_conf" ]; then
        ux_info "Found: ~/.config/uv/uv.toml (user-managed${target:+ → $target})"
        echo ""
        ux_section "Content:"
        sed 's/^/    /' "$uv_conf"
    elif [ -n "$target" ]; then
        ux_warning "Symlink target does not exist: $target"
    else
        ux_success "No ~/.config/uv/uv.toml (expected: settings come from shell-common/env/uv.sh)"
    fi
    echo ""
}

# Compare UV_EXTRA_INDEX_URL with what env/uv.sh derives from the setup mode.
_check_uv_mode_match() {
    local mode expected=""
    mode="$(_dotfiles_setup_mode)"
    _format_setting "Setup mode" "${mode:-[NOT SET]}"

    if [ "$mode" = internal ]; then
        expected="${DOTFILES_UV_EXTRA_INDEX_URL-}"
        case "$expected" in
            "" | *example.invalid*)
                ux_warning "Mismatch: internal mode without a registry URL"
                ux_bullet "Set DOTFILES_UV_EXTRA_INDEX_URL in shell-common/env/internal.local.sh, then open a new shell"
                return 0
                ;;
        esac
    fi
    if [ "${UV_EXTRA_INDEX_URL-}" = "$expected" ]; then
        ux_success "UV_EXTRA_INDEX_URL matches setup mode: ${mode:-[NOT SET]}"
    else
        ux_warning "Mismatch: UV_EXTRA_INDEX_URL is '${UV_EXTRA_INDEX_URL-}', setup mode expects '${expected}'"
        ux_bullet "Open a new shell, or look for another place that exports it"
    fi
}

check_uv_environment() {
    ux_header "3. Environment Variables"

    ux_section "Proxy Settings (uv uses standard env vars)"
    _format_setting "http_proxy" "${http_proxy:-[NOT SET]}"
    _format_setting "HTTP_PROXY" "${HTTP_PROXY:-[NOT SET]}"
    _format_setting "https_proxy" "${https_proxy:-[NOT SET]}"
    _format_setting "HTTPS_PROXY" "${HTTPS_PROXY:-[NOT SET]}"
    _format_setting "NO_PROXY" "${NO_PROXY:-[NOT SET]}"
    echo ""

    ux_section "CA/SSL Settings"
    _format_setting "SSL_CERT_FILE" "${SSL_CERT_FILE:-[NOT SET]}"
    _format_setting "REQUESTS_CA_BUNDLE" "${REQUESTS_CA_BUNDLE:-[NOT SET]}"
    echo ""

    ux_section "UV Specific"
    _format_setting "UV_INDEX_URL" "${UV_INDEX_URL:-[NOT SET]}"
    _format_setting "UV_EXTRA_INDEX_URL" "${UV_EXTRA_INDEX_URL:-[NOT SET]}"
    _format_setting "UV_SYSTEM_CERTS" "${UV_SYSTEM_CERTS:-[NOT SET]}"
    _format_setting "UV_NATIVE_TLS" "${UV_NATIVE_TLS:-[NOT SET]}"
    _check_uv_mode_match
    echo ""
}

check_uv_connectivity() {
    ux_header "4. Repository Connectivity Test"

    if ! have_command curl; then
        ux_warning "curl not found - skipping connectivity test"
        return 1
    fi

    # Every configured extra index: a user-managed uv.toml (TOML array) and
    # UV_EXTRA_INDEX_URL (space-separated list)
    local tested=0 toml_urls url http_code
    toml_urls=$(_uv_toml_get extra-index-url | tr -d '[]"' | tr ', ' '\n' | grep '^http')

    for url in $toml_urls ${UV_EXTRA_INDEX_URL-}; do
        ux_section "Extra Index: $url"
        http_code=$(curl -s -w "%{http_code}" -o /dev/null --connect-timeout 5 --max-time 10 "$url" 2>/dev/null)
        case "$http_code" in
            200 | 301 | 302 | 404)
                ux_success "Accessible (HTTP $http_code)"
                ;;
            *)
                ux_warning "NOT accessible (HTTP $http_code)"
                ux_info "Possible causes:"
                ux_bullet "Network connectivity issue"
                ux_bullet "Proxy settings are misconfigured"
                ux_bullet "system certificates not enabled (UV_SYSTEM_CERTS: internal mode exports it, for the corporate CA)"
                ;;
        esac
        tested=$((tested + 1))
    done

    if [ "$tested" -eq 0 ]; then
        ux_info "No extra index URLs configured (using default public PyPI only)"
    fi
    echo ""
}

# ============================================================
# Main function with sub-command handling
# ============================================================

check_uv_help() {
    ux_usage "check_uv" "[config|files|env|connectivity|all]" "Comprehensive uv configuration diagnostic script"
    ux_bullet "config - Show uv version and settings"
    ux_bullet "files - Check uv config files"
    ux_bullet "env - Show environment variables"
    ux_bullet "connectivity - Test repository connectivity"
    ux_bullet "all - Run all checks (default)"
}

main() {
    local cmd="${1:-all}"

    case "$cmd" in
        -h | --help)
            check_uv_help
            return 0
            ;;
        config)
            check_uv_config
            ;;
        files)
            check_uv_config_files
            ;;
        env)
            check_uv_environment
            ;;
        connectivity)
            check_uv_connectivity
            ;;
        all)
            check_uv_config
            check_uv_config_files
            check_uv_environment
            check_uv_connectivity
            ;;
        *)
            check_uv_help
            exit 1
            ;;
    esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ] || [ -z "${BASH_SOURCE[0]}" ]; then
    main "$@"
fi
