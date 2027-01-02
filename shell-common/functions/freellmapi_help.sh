#!/bin/sh
# shell-common/functions/freellmapi_help.sh
# FreeLLMAPI help function (manual install, docs/guide/freellmapi.md, #2416)

case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac

_freellmapi_help_summary() {
    ux_info "Usage: freellmapi-help [section|--list|--all]"
    ux_bullet "sections"
    ux_bullet_sub "install: port check | install.sh | ping"
    ux_bullet_sub "clients: claude | codex | opencode | hermes"
    ux_bullet_sub "trouble: port | TLS | guide"
    ux_bullet_sub "details: freellmapi-help <section>  (example: freellmapi-help clients)"
}

_freellmapi_help_list_sections() {
    ux_bullet "sections"
    ux_bullet_sub "install"
    ux_bullet_sub "clients"
    ux_bullet_sub "trouble"
}

_freellmapi_help_rows_install() {
    ux_table_row "port check" "ss -ltn | grep ':3001'" "Before install"
    ux_table_row "install" "curl -fsSL https://freellmapi.co/install.sh | PORT=<PORT> bash" "Default port 3001"
    ux_table_row "ping" "curl -s http://127.0.0.1:<PORT>/api/ping" "Health check"
    ux_table_row "unified key" "env file 0600: ~/.config/freellmapi/env" "Dashboard Keys page"
}

_freellmapi_help_rows_clients() {
    ux_table_row "claude" "npx freellmapi launch --url http://localhost:<PORT>" "No credentials on disk"
    ux_table_row "codex" "npx freellmapi launch-codex --url http://localhost:<PORT>" "No config change"
    ux_table_row "opencode" "opencode auth login" "Never run setup-opencode in external mode"
    ux_table_row "hermes" "./hermes/freellmapi.sh [add|default]" "Key from the env file"
}

_freellmapi_help_rows_trouble() {
    ux_bullet "Port in use: change PORT in ~/freellmapi/.env, then docker compose up -d"
    ux_bullet "UNABLE_TO_VERIFY_LEAF_SIGNATURE: mount the corporate CA via docker-compose.override.yml"
    ux_bullet "Full guide: docs/guide/freellmapi.md"
}

_freellmapi_help_render_section() {
    ux_section "$1"
    "$2"
}

_freellmapi_help_section_rows() {
    case "$1" in
        install)
            _freellmapi_help_rows_install
            ;;
        clients | client)
            _freellmapi_help_rows_clients
            ;;
        trouble | troubleshooting)
            _freellmapi_help_rows_trouble
            ;;
        *)
            ux_error "Unknown freellmapi-help section: $1"
            ux_info "Try: freellmapi-help --list"
            return 1
            ;;
    esac
}

_freellmapi_help_full() {
    ux_header "FreeLLMAPI Quick Commands"

    _freellmapi_help_render_section "Install" _freellmapi_help_rows_install
    _freellmapi_help_render_section "Clients" _freellmapi_help_rows_clients
    _freellmapi_help_render_section "Troubleshooting" _freellmapi_help_rows_trouble
}

freellmapi_help() {
    case "${1:-}" in
        "" | -h | --help | help)
            _freellmapi_help_summary
            ;;
        --list | list | section | sections)
            _freellmapi_help_list_sections
            ;;
        --all | all)
            _freellmapi_help_full
            ;;
        *)
            _freellmapi_help_section_rows "$1"
            ;;
    esac
}

alias freellmapi-help='freellmapi_help'

# Help registry (#2135): skipped when sourced without util/help_registry.sh.
command -v _register_help >/dev/null 2>&1 || return 0
_register_help freellmapi_help "[AI/LLM] FreeLLMAPI free LLM router" ai
