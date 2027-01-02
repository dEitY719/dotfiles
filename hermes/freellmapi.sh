#!/bin/bash
# hermes/freellmapi.sh: wire FreeLLMAPI into Hermes (#2746)
#
# Usage: ./hermes/freellmapi.sh [add|default]
#   add      add providers.freellmapi; the default provider stays.
#            hermes/setup.sh runs this.
#   default  make FreeLLMAPI the default model. Run by hand only.
# Key and address come from ~/.config/freellmapi/env; without a key, nothing
# is written. Values are never printed.

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHELL_COMMON="${_SCRIPT_DIR%/hermes}/shell-common"

source "${SHELL_COMMON}/tools/ux_lib/ux_lib.sh"
source "${SHELL_COMMON}/lib/freellmapi_env.sh"

_hermes_set() {
	hermes config set "$1" "$2" >/dev/null 2>&1 && return 0
	ux_warning "Could not set $1"
	return 1
}

# Set $1 to $2 only when hermes has no value for it.
_hermes_set_missing() {
	hermes config get "$1" >/dev/null 2>&1 || _hermes_set "$1" "$2"
}

main() {
	local action="${1:-add}" key url default_url=http://localhost:3002/v1
	case "$action" in
	add | default) ;;
	*)
		ux_usage "./hermes/freellmapi.sh" "[add|default]" "Wire FreeLLMAPI into Hermes"
		return 2
		;;
	esac

	key=$(freellmapi_env_value FREELLMAPI_API_KEY)
	url=$(freellmapi_env_value FREELLMAPI_BASE_URL)
	if [ -z "$key" ]; then
		ux_info "FreeLLMAPI skipped: no FREELLMAPI_API_KEY in ~/.config/freellmapi/env (docs/guide/freellmapi.md)"
		[ "$action" = add ]
		return
	fi
	if ! command -v hermes >/dev/null 2>&1; then
		ux_info "hermes not on PATH — FreeLLMAPI skipped"
		[ "$action" = add ]
		return
	fi

	if [ "$action" = add ]; then
		# An address the user typed into hermes wins over the built-in default.
		if [ -n "$url" ]; then
			_hermes_set providers.freellmapi.base_url "$url" || return 1
		else
			_hermes_set_missing providers.freellmapi.base_url "$default_url" || return 1
		fi
		_hermes_set providers.freellmapi.api_key "$key" || return 1
		_hermes_set_missing providers.freellmapi.name FreeLLMAPI || return 1
		_hermes_set_missing providers.freellmapi.default_model auto || return 1
		ux_success "Hermes provider freellmapi is set (default provider unchanged)"
	else
		_hermes_set model.provider custom || return 1
		_hermes_set model.default auto || return 1
		_hermes_set model.base_url "${url:-$default_url}" || return 1
		_hermes_set model.api_key "$key" || return 1
		ux_success "FreeLLMAPI is now the Hermes default model"
		ux_info "HERMES_LLM_* values, if you use them, override base_url/api_key on the next ./hermes/setup.sh"
	fi
}

main "$@"
