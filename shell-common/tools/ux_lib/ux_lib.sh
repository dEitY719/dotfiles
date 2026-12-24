#!/bin/sh
# shellcheck shell=bash

# ~/dotfiles/shell-common/tools/ux_lib/ux_lib.sh
# Central UX library for consistent styling across all dotfiles scripts
# POSIX-compliant with bash/zsh-specific optimizations where needed

# This library provides:
# - Semantic color definitions (use UX_PRIMARY instead of 'blue')
# - Standard output functions (ux_header, ux_success, ux_error, etc.)
# - Progress indicators (spinners)
# - Interactive prompts (confirmations)
# - Table formatting helpers

# =============================================================================
# Shell Detection
# =============================================================================

_UX_IS_BASH=false
_UX_IS_ZSH=false

if [ -n "$BASH_VERSION" ]; then
    _UX_IS_BASH=true
elif [ -n "$ZSH_VERSION" ]; then
    _UX_IS_ZSH=true
fi

# =============================================================================
# Color Definitions (tput-based with fallback to empty strings)
# =============================================================================

_UX_DISABLE_ANSI=false
if [ "${DOTFILES_TEST_MODE:-}" = "1" ] || [ "${TERM:-}" = "dumb" ] || [ -n "${NO_COLOR:-}" ]; then
    _UX_DISABLE_ANSI=true
fi

# Determine directory where this script is located
# This allows the library to be self-contained and portable
if $_UX_IS_BASH; then
    UX_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
elif $_UX_IS_ZSH; then
    UX_LIB_DIR="${0:h}"
else
    # A sourced file cannot locate itself in POSIX sh ($0 is the caller).
    UX_LIB_DIR="${SHELL_COMMON:-$HOME/dotfiles/shell-common}/tools/ux_lib"
fi

# Text styles + semantic colors (named by purpose, not appearance).
# Use these instead of direct color codes for consistency.
#   UX_PRIMARY blue (headers)   UX_SUCCESS green   UX_WARNING yellow
#   UX_ERROR   red              UX_INFO    cyan    UX_MUTED   gray
export UX_BOLD UX_DIM UX_RESET
export UX_PRIMARY UX_SUCCESS UX_WARNING UX_ERROR UX_INFO UX_MUTED

# Per-capability tput lookup (the original slow path, one fork per cap).
_ux_tput_cap() {
    tput "$@" 2>/dev/null || echo ""
}

# Startup cost (#2129): one `tput -S` fork fetches `colors` + `sgr0`. For the
# xterm/screen/tmux terminfo families with 16+ colors every other cap is plain
# ECMA-48 SGR, so it is spelled as a literal (byte-identical to what their
# terminfo returns); only sgr0 varies (`\e(B\e[m` vs `\e[m\017`) and comes
# from tput. Any other TERM (rxvt, konsole, *-direct, ...), tput missing, unknown
# TERM or <16 colors falls back to per-cap tput, so behavior is unchanged.
UX_BOLD="" UX_DIM="" UX_RESET=""
UX_PRIMARY="" UX_SUCCESS="" UX_WARNING="" UX_ERROR="" UX_INFO="" UX_MUTED=""
if ! $_UX_DISABLE_ANSI; then
    _ux_nl='
'
    _ux_ti=""
    case "${TERM:-}" in
        *-direct*) ;;
        # Not `screen*`: screen.rxvt / screen.konsole* inherit rxvt/konsole caps.
        xterm-256color | xterm-16color | xterm-88color | screen | screen-* | screen.xterm* | tmux*)
            _ux_ti=$(printf 'colors\nsgr0\n' | tput -S 2>/dev/null) || _ux_ti=""
            ;;
    esac
    _ux_colors=${_ux_ti%%"$_ux_nl"*}
    case "$_ux_colors" in '' | *[!0-9]*) _ux_colors=0 ;; esac
    if [ "$_ux_colors" -ge 16 ] && [ "$_ux_ti" != "$_ux_colors" ] && { $_UX_IS_BASH || $_UX_IS_ZSH; }; then
        _ux_esc=$'\033'
        UX_BOLD="${_ux_esc}[1m"
        UX_DIM="${_ux_esc}[2m"
        UX_RESET=${_ux_ti#*"$_ux_nl"}
        UX_PRIMARY="${_ux_esc}[34m"
        UX_SUCCESS="${_ux_esc}[32m"
        UX_WARNING="${_ux_esc}[33m"
        UX_ERROR="${_ux_esc}[31m"
        UX_INFO="${_ux_esc}[36m"
        UX_MUTED="${_ux_esc}[90m"
    else
        UX_BOLD=$(_ux_tput_cap bold)
        UX_DIM=$(_ux_tput_cap dim)
        UX_RESET=$(_ux_tput_cap sgr0)
        UX_PRIMARY=$(_ux_tput_cap setaf 4)
        UX_SUCCESS=$(_ux_tput_cap setaf 2)
        UX_WARNING=$(_ux_tput_cap setaf 3)
        UX_ERROR=$(_ux_tput_cap setaf 1)
        UX_INFO=$(_ux_tput_cap setaf 6)
        UX_MUTED=$(_ux_tput_cap setaf 8)
    fi
    unset _ux_nl _ux_ti _ux_colors _ux_esc
fi
unset -f _ux_tput_cap

# =============================================================================
# Standard Output Functions
# =============================================================================

# Display a prominent header with box drawing
# Usage: ux_header "My Title"
ux_header() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local text="$1"
    local width=60

    # ${#text} counts characters, not terminal columns — CJK/한글처럼
    # 2칸을 차지하는 wide character가 섞이면 border/padding이 어긋난다.
    # `wc -L`은 locale-aware하게 실제 표시 폭을 반환한다.
    local text_width
    text_width=$(printf '%s' "$text" | wc -L)
    if [ "$text_width" -gt "$width" ]; then
        width=$text_width
    fi

    local pad=$((width - text_width))
    local padding=""
    if [ "$pad" -gt 0 ]; then
        padding=$(printf '%*s' "$pad" '')
    fi

    # `seq` (an external command) is unaffected by shell parser mode, unlike
    # zsh's native `{1..N}` brace-range syntax — that extension is disabled
    # under `emulate -L sh` (used throughout shell-common for POSIX word-
    # splitting), which silently turns `{1..N}` into a literal string and
    # collapses the border to a single character. Use `seq` unconditionally.
    local border
    border=$(printf '═%.0s' $(seq 1 $((width + 2))))

    echo ""
    printf "%s%s╔%s╗%s\n" "${UX_BOLD}" "${UX_PRIMARY}" "$border" "${UX_RESET}"
    printf "%s%s║%s %s%s %s%s║%s\n" "${UX_BOLD}" "${UX_PRIMARY}" "${UX_RESET}" "$text" "$padding" "${UX_BOLD}" "${UX_PRIMARY}" "${UX_RESET}"
    printf "%s%s╚%s╝%s\n" "${UX_BOLD}" "${UX_PRIMARY}" "$border" "${UX_RESET}"
    echo ""
}

# Display a section header with underline
# Usage: ux_section "Section Name"
ux_section() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local title="$1"
    echo ""
    printf "%s%s%s%s\n" "${UX_BOLD}" "${UX_PRIMARY}" "$title" "${UX_RESET}"

    # seq, not zsh `{1..N}`: see ux_header (brace ranges die under emulate -L sh).
    printf "%s%s%s%s\n" "${UX_BOLD}" "${UX_PRIMARY}" "$(printf '─%.0s' $(seq 1 ${#title}))" "${UX_RESET}"
}

# Display a success message with checkmark
# Usage: ux_success "Operation completed"
ux_success() {
    printf "%s%s✅%s %s\n" "${UX_BOLD}" "${UX_SUCCESS}" "${UX_RESET}" "$1"
}

# Display an error message with X mark (to stderr)
# Usage: ux_error "Something went wrong"
ux_error() {
    printf "%s%s❌%s %s\n" "${UX_BOLD}" "${UX_ERROR}" "${UX_RESET}" "$1" >&2
}

# Display a warning message with warning sign
# Usage: ux_warning "This might cause issues"
ux_warning() {
    printf "%s%s⚠️%s  %s\n" "${UX_BOLD}" "${UX_WARNING}" "${UX_RESET}" "$1"
}

# Display an info message with info icon
# Usage: ux_info "For your information"
ux_info() {
    # Empty arg = caller wanted a blank-line separator (the convention in
    # 60+ call sites). Without this branch the icon prints alone, which
    # looks like a half-rendered bullet between blocks.
    if [ -z "$1" ]; then
        printf '\n'
        return 0
    fi
    printf "%s%sℹ️%s  %s\n" "${UX_BOLD}" "${UX_INFO}" "${UX_RESET}" "$1"
}

# Display a step indicator
# Usage: ux_step 1 "First step"
ux_step() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local step_num="$1"
    local step_text="$2"
    printf "%s%s[%s]%s %s\n" "${UX_BOLD}" "${UX_PRIMARY}" "$step_num" "${UX_RESET}" "$step_text"
}

# =============================================================================
# Progress Indicators
# =============================================================================

# Show a spinner while a background process runs
# Usage: ux_spinner <pid> "Loading message"
ux_spinner() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local pid=$1
    local message="${2:-Processing}"
    local delay=0.1
    local frames='⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏'
    local i=0
    # Declared once, outside the loop: re-running `local` on an existing
    # local makes zsh print `frame_char=...` every iteration (#1983).
    local frame_char

    # Hide cursor
    tput civis 2>/dev/null || true

    # Safety: Restore cursor on Ctrl+C or exit
    trap 'tput cnorm 2>/dev/null || true' EXIT INT TERM

    while kill -0 "$pid" 2>/dev/null; do
        # cut is external, so the field number is shell-independent (#1983)
        frame_char=$(echo "$frames" | cut -d' ' -f$((i + 1)))
        printf "\r%s%s%s %s..." "${UX_INFO}" "$frame_char" "${UX_RESET}" "$message"
        i=$(((i + 1) % 10))

        sleep "$delay"
    done

    # Show cursor
    tput cnorm 2>/dev/null || true
    trap - EXIT INT TERM

    # Clear the line and show completion
    printf "\r%s✅%s %s... Done!\n" "${UX_SUCCESS}" "${UX_RESET}" "$message"
}

# Run a command with spinner
# Usage: ux_with_spinner "Message" command args...
ux_with_spinner() {
    # No zsh compat guard: sh emulation would leak into the caller's command.
    local message="$1"
    shift
    local cmd="$*"

    # Create temp file for output
    local temp_log
    temp_log=$(mktemp "${TMPDIR:-/tmp}/ux_spinner.XXXXXX") || {
        ux_error "Cannot create a temp file for $message"
        return 1
    }

    # Run command in background (>| : mktemp already created it, noclobber-safe)
    eval "$cmd" >|"$temp_log" 2>&1 &
    local pid=$!

    # Show spinner in a subshell so its traps do not replace the caller's
    (ux_spinner "$pid" "$message")

    # Check result (|| keeps a caller's set -e from skipping the log replay)
    local exit_code=0
    wait "$pid" || exit_code=$?

    if [ $exit_code -eq 0 ]; then
        ux_success "$message completed"
    else
        ux_error "$message failed (exit code: $exit_code)"
        if [ -s "$temp_log" ]; then
            echo "${UX_MUTED}--- Error output ---${UX_RESET}" >&2
            cat "$temp_log" >&2
            echo "${UX_MUTED}-------------------${UX_RESET}" >&2
        fi
    fi

    rm -f "$temp_log"
    return $exit_code
}

# Run a command with a Python-based Rich progress bar or a basic spinner fallback
# Usage: ux_with_progress "Message" command args...
ux_with_progress() {
    # No zsh compat guard: see ux_with_spinner.
    local message="$1"
    shift
    local cmd="$*"
    local progress_script="${UX_LIB_DIR}/ux_progress.py"

    # Check if the script and Python + rich are available
    if [ -f "$progress_script" ] && command -v python3 >/dev/null 2>&1 && python3 -c "import rich" >/dev/null 2>&1; then
        # Use rich Python progress bar
        python3 "$progress_script" "$message" "$cmd"
        return $?
    else
        # Fallback to basic spinner
        ux_warning "Rich progress bar unavailable. Falling back to basic spinner."
        ux_with_spinner "$message" "$cmd"
        return $?
    fi
}

# Simple progress dots (for lighter feedback)
# Usage: ux_progress_dots <pid>
ux_progress_dots() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local pid=$1
    while kill -0 "$pid" 2>/dev/null; do
        printf "."
        sleep 0.5
    done
    echo ""
}

# =============================================================================
# Interactive Prompts
# =============================================================================

# Ask for confirmation (yes/no)
# Usage: if ux_confirm "Are you sure?" "n"; then ... fi
# Second argument is default: "y" or "n"
#
# Prompts are written to stderr so they remain visible when the caller
# captures stdout (e.g., inside $(...)). Return value is conveyed via
# exit code, so no stdout pollution either way.
ux_confirm() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local prompt="$1"
    local default="${2:-n}"
    local response

    if [ "$default" = "y" ]; then
        printf "%s❓%s %s [Y/n]: " "${UX_WARNING}" "${UX_RESET}" "$prompt" >&2
    else
        printf "%s❓%s %s [y/N]: " "${UX_WARNING}" "${UX_RESET}" "$prompt" >&2
    fi

    read -r response
    response="${response:-$default}"

    case "$response" in
        [Yy]) return 0 ;;
        *) return 1 ;;
    esac
}

# Ask for text input with validation
# Usage: result=$(ux_input "Enter name:" "^[a-zA-Z]+$")
#
# The prompt is written to stderr so it remains visible when the caller
# captures stdout with $(...). The user's validated response is written
# to stdout — that is the function's return value. Matches bash's own
# `read -p` convention, which also routes the prompt to stderr.
ux_input() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local prompt="$1"
    local pattern="${2:-.*}"
    local response

    while true; do
        printf "%s❯%s %s " "${UX_INFO}" "${UX_RESET}" "$prompt" >&2
        # EOF (closed/piped stdin): accept the empty answer if the pattern
        # allows it (default), else fail instead of re-prompting forever.
        if ! read -r response && [ -z "$response" ]; then
            if echo "" | grep -qE "$pattern"; then
                echo ""
                return 0
            fi
            return 1
        fi

        if echo "$response" | grep -qE "$pattern"; then
            echo "$response"
            return 0
        else
            ux_error "Invalid input. Please try again."
        fi
    done
}

# Display an interactive menu using a Python script or basic fallback
# Usage: result=$(ux_menu "Select option:" "Option 1" "Option 2" "Option 3")
# Returns 0-based index or empty string if cancelled/failed
ux_menu() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local title="$1"
    shift
    local menu_script="${UX_LIB_DIR}/ux_menu.py"

    # Check if the script and Python + rich are available
    if [ -f "$menu_script" ] && command -v python3 >/dev/null 2>&1 && python3 -c "import rich" >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
        # Use rich Python menu
        local config
        # "$@" (not a word-split string): plain zsh does not split unquoted vars (#1983)
        config=$(jq -n \
            --arg title "$title" \
            --argjson options "$(printf '%s\n' "$@" | jq -R . | jq -s .)" \
            '{title: $title, options: $options, allow_cancel: true}')

        local result
        # Pass config as argument, ensuring stdin is connected to tty for interaction
        result=$(python3 "$menu_script" "$config" </dev/tty)
        local py_exit_code=$?

        # Check Python script's exit code for cancellation
        if [ $py_exit_code -eq 0 ]; then
            echo "$result"
        else
            # User cancelled or invalid input
            return 1
        fi
    else
        # Fallback to basic menu. UI goes to stderr so callers capturing
        # $(ux_menu ...) get only the index, as with the Python path (#1990).
        local i=1 opt choice
        {
            ux_warning "Python 'rich' or 'jq' not found. Falling back to basic menu."
            echo ""
            ux_section "$title"
            for opt in "$@"; do
                echo "  ${UX_PRIMARY}$i)${UX_RESET} $opt"
                i=$((i + 1))
            done
            echo "  ${UX_MUTED}0) Cancel${UX_RESET}"
            echo ""
            printf "%s❯%s Select: " "${UX_INFO}" "${UX_RESET}"
        } >&2
        read -r choice

        case "$choice" in '' | *[!0-9]*) choice=0 ;; esac
        if [ "$choice" -ge 1 ] && [ "$choice" -lt "$i" ]; then
            echo $((choice - 1))
        else
            ux_info "Cancelled." >&2
            return 1
        fi
    fi
}

# =============================================================================
# Table Formatting
# =============================================================================

# Display a table row with 2-4 columns. A 4th column switches to the narrow
# 20/13/44 layout; the last column is never padded, so wide characters
# (Korean descriptions) cannot misalign anything.
# Usage: ux_table_row "Column 1" "Column 2" "Column 3" ["Column 4"]
ux_table_row() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local col1="$1"
    local col2="$2"
    local col3="${3:-}"
    local col4="${4:-}"
    local label="$col1"

    # 20자를 넘는 라벨은 %-20s 가 자르지 않고 그대로 밀어내 구분자와 뒤 컬럼의
    # 정렬을 깨뜨린다. 라벨을 따로 한 줄에 내보내고 이어지는 줄의 라벨 칸을
    # 비워, 구분자가 평범한 행과 같은 열에 오게 한다.
    # ${#col1}은 문자 수를 셀 뿐 터미널 표시 폭이 아니다 — CJK/한글처럼 2칸을
    # 차지하는 wide character가 섞이면 어긋난다(ux_header와 동일 이유).
    # `wc -L`로 locale-aware 표시 폭을 구한다.
    local col1_width
    col1_width=$(printf '%s' "$col1" | wc -L)
    if [ "$col1_width" -gt 20 ]; then
        printf "  ${UX_PRIMARY}%s${UX_RESET}\n" "$col1"
        label=""
    fi

    if [ -n "$col4" ]; then
        printf "  ${UX_PRIMARY}%-20s${UX_RESET} ${UX_MUTED}│${UX_RESET} %-13s ${UX_MUTED}│${UX_RESET} %-44s ${UX_MUTED}│${UX_RESET} %s\n" "$label" "$col2" "$col3" "$col4"
    elif [ -n "$col3" ]; then
        printf "  ${UX_PRIMARY}%-20s${UX_RESET} ${UX_MUTED}│${UX_RESET} %-30s ${UX_MUTED}│${UX_RESET} %s\n" "$label" "$col2" "$col3"
    else
        printf "  ${UX_PRIMARY}%-20s${UX_RESET} ${UX_MUTED}:${UX_RESET} %s\n" "$label" "$col2"
    fi
}

# Display table header
# Usage: ux_table_header "Column 1" "Column 2" "Column 3" ["Column 4"]
ux_table_header() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local col1="$1"
    local col2="$2"
    local col3="${3:-}"
    local col4="${4:-}"

    if [ -n "$col4" ]; then
        printf "  ${UX_BOLD}%-20s${UX_RESET} ${UX_MUTED}│${UX_RESET} ${UX_BOLD}%-13s${UX_RESET} ${UX_MUTED}│${UX_RESET} ${UX_BOLD}%-44s${UX_RESET} ${UX_MUTED}│${UX_RESET} ${UX_BOLD}%s${UX_RESET}\n" "$col1" "$col2" "$col3" "$col4"

        printf "  ${UX_MUTED}%s${UX_RESET}\n" "$(printf '─%.0s' $(seq 1 98))"
    elif [ -n "$col3" ]; then
        printf "  ${UX_BOLD}%-20s${UX_RESET} ${UX_MUTED}│${UX_RESET} ${UX_BOLD}%-30s${UX_RESET} ${UX_MUTED}│${UX_RESET} ${UX_BOLD}%s${UX_RESET}\n" "$col1" "$col2" "$col3"

        printf "  ${UX_MUTED}%s${UX_RESET}\n" "$(printf '─%.0s' $(seq 1 80))"
    else
        printf "  ${UX_BOLD}%-20s${UX_RESET}   ${UX_BOLD}%s${UX_RESET}\n" "$col1" "$col2"

        printf "  ${UX_MUTED}%s${UX_RESET}\n" "$(printf '─%.0s' $(seq 1 60))"
    fi
}

# =============================================================================
# List Formatting
# =============================================================================

# Display a bullet point
# Usage: ux_bullet "Item description"
ux_bullet() {
    printf "  ${UX_PRIMARY}◆${UX_RESET} %s\n" "$1"
}

# Display a second-level bullet point (deeper indentation + alternate bullet)
# Usage: ux_bullet_sub "Nested item description"
# Old style: ◦
ux_bullet_sub() {
    printf "    ${UX_INFO}•${UX_RESET} %s\n" "$1"
}

# Display a dim, 2-space indented detail line under a status line (#2337).
# No bullet; with colour off (UX_DIM empty) only the indent remains.
# Usage: ux_detail "plugin@mkt: 0.3.1 -> 0.3.2"
ux_detail() {
    printf "  %s%s%s\n" "${UX_DIM}" "$1" "${UX_RESET}"
}

# Display a numbered item
# Usage: ux_numbered 1 "First item"
ux_numbered() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local num="$1"
    local text="$2"
    printf "  ${UX_PRIMARY}%2d.${UX_RESET} %s\n" "$num" "$text"
}

# =============================================================================
# Dividers and Spacing
# =============================================================================

# Print a horizontal divider
# Usage: ux_divider
ux_divider() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local width="${1:-60}"

    printf "${UX_MUTED}%s${UX_RESET}\n" "$(printf '─%.0s' $(seq 1 "$width"))"
}

# Print a thick divider
# Usage: ux_divider_thick
ux_divider_thick() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local width="${1:-60}"

    printf "${UX_MUTED}%s${UX_RESET}\n" "$(printf '═%.0s' $(seq 1 "$width"))"
}

# =============================================================================
# Error Handling
# =============================================================================

# Standard error handler for use with trap
# Usage: trap 'ux_handle_error ${LINENO} "${FUNCNAME[0]}"' ERR
ux_handle_error() {
    local exit_code=$?
    local line_no="${1:-unknown}"
    local func_name="${2:-script}"

    ux_error "Error in ${func_name} at line ${line_no} (exit code: ${exit_code})"
    return "$exit_code"
}

# Enable error trapping for strict mode
# Usage: ux_enable_error_trap (call at start of function)
ux_enable_error_trap() {
    # Plain sh has no `set -E` or ERR trap (dash exits on the unknown option).
    if ! $_UX_IS_BASH && ! $_UX_IS_ZSH; then
        set -e
        return 0
    fi
    set -eE
    trap 'ux_handle_error ${LINENO} "${FUNCNAME[0]}"' ERR
}

# =============================================================================
# Utility Functions
# =============================================================================

# Check if command exists and show appropriate message
# Usage: if ux_require "docker"; then ... fi
ux_require() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local tool_name="$1"
    local msg="${2:-$tool_name is required but not installed}"

    if ! command -v "$tool_name" >/dev/null 2>&1; then
        ux_error "$msg"
        return 1
    fi
    return 0
}

# Show usage help template
# Usage: ux_usage "command_name" "arg1 arg2" "Description of command"
ux_usage() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local cmd_name="$1"
    local args="$2"
    local description="${3:-}"

    ux_section "Usage"
    echo "  ${UX_SUCCESS}$cmd_name${UX_RESET} ${UX_MUTED}$args${UX_RESET}"

    if [ -n "$description" ]; then
        echo ""
        echo "  $description"
    fi
    echo ""
}

# =============================================================================
# Log Filtering
# =============================================================================

# Filter logs and colorize based on keywords (ERROR, WARN, INFO)
# Usage: some_command_producing_logs | ux_filter_logs "custom_pattern"
ux_filter_logs() {
    [ -n "${ZSH_VERSION-}" ] && emulate -L sh
    local pattern="${1:-ERROR|WARN}" # Default pattern to highlight
    local color_error="${UX_ERROR}"
    local color_warn="${UX_WARNING}"
    local color_info="${UX_INFO}"
    local reset="${UX_RESET}"
    local line

    while IFS= read -r line; do
        if echo "$line" | grep -q "ERROR"; then
            echo "${color_error}${line}${reset}"
        elif echo "$line" | grep -q "WARN"; then
            echo "${color_warn}${line}${reset}"
        elif echo "$line" | grep -q "INFO"; then
            echo "${color_info}${line}${reset}"
        else
            echo "$line"
        fi
    done
}
