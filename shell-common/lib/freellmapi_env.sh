#!/bin/sh
# shell-common/lib/freellmapi_env.sh
# Reader for ~/.config/freellmapi/env (#2746), the one place holding the
# unified key (FREELLMAPI_API_KEY) and the optional FREELLMAPI_BASE_URL.
# Only defines a function, so no interactive guard (mirrors dotfiles_backup.sh).

# Print variable $1 as set by the env file; empty when the file or value is
# absent. Inherited environment values never count.
freellmapi_env_value() {
    [ -f "$HOME/.config/freellmapi/env" ] || return 0
    (
        unset FREELLMAPI_API_KEY FREELLMAPI_BASE_URL
        . "$HOME/.config/freellmapi/env" >/dev/null 2>&1
        eval "printf '%s' \"\${$1-}\""
    )
}
