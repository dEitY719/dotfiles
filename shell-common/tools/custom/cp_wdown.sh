#!/bin/bash
# shell-common/tools/custom/cp_wdown.sh
# Copy files from Windows "Downloads" to WSL ~/downloads with robust path resolution.
# Bash-specific (uses local -a, (( )), mapfile, compgen). Lives in tools/custom/ so
# it is NOT auto-sourced. The user-facing function comes from the wrapper in
# shell-common/functions/cp_wdown.sh, which runs this script.
# PATH executable since #2195 (~/.local/bin/cp-wdown via config/symlinks.conf).

# Resolve the ~/.local/bin symlink so init.sh is found next to the real file.
# shellcheck source=/dev/null
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/init.sh" || exit 1

cp_wdown() {
    # ✅ getopts initialization: prevent OPTIND state from previous calls
    local OPTIND=1

    local dest="$HOME/downloads"
    local src="" recursive=0 force=0 verbose=0 dryrun=0

    # Handle --help directly (optional)
    if [ "${1-}" = "--help" ]; then
        set -- -h
    fi

    while getopts ":d:s:nrvfh" opt; do
        case "$opt" in
        d) dest="$OPTARG" ;;
        s) src="$OPTARG" ;;
        n) dryrun=1 ;;
        r) recursive=1 ;;
        f) force=1 ;;
        v) verbose=1 ;;
        h)
            cat <<'EOF'
Usage: cp_wdown [options] <file1> [file2] ...

Copies files from Windows Downloads folder to WSL destination.
Default destination: ~/downloads

Options:
  -d <dest>   Destination folder (default: ~/downloads)
  -s <src>    Source folder (default: Windows "Downloads")
  -r          Recursive copy (for directories)
  -f          Force overwrite (no prompt)
  -v          Verbose output
  -n          Dry-run (show commands, do not copy)
  -h          Show this help

Examples:
  # Copy specific file from Windows Downloads
  cp_wdown report.pdf         # Works without quotes
  cp_wdown "report.pdf"       # Safe with quotes

  # File names with spaces
  cp_wdown "invoice March.pdf"

  # Pattern matching (must be quoted!)
  cp_wdown "*.deb"
  cp_wdown "*.zip"

  # Multiple files
  cp_wdown report.pdf plan.xlsx

  # Copy directory recursively
  cp_wdown -r "project_folder"

  # Force overwrite existing files
  cp_wdown -f "*.iso"

  # Change destination folder
  cp_wdown -d ~/backup "*.mp4"

  # Specify source folder directly (e.g., Windows Desktop)
  cp_wdown -s "/mnt/c/Users/<name>/Desktop" "*.pptx"

  # Simulation mode (preview what will be copied)
  cp_wdown -n -v "*.tar.gz"

Notes:
- Patterns (*.zip, *.deb, etc.) MUST be quoted
  (Otherwise they expand in current WSL directory and fail to match)
- Regular filenames work without quotes
  (But MUST be quoted if they contain spaces or special characters)
- Exit status is 0 only when every file was found and copied, else 1
EOF
            return 0
            ;;
        \?)
            ux_error "Unknown option: -$OPTARG"
            return 1
            ;;
        :)
            ux_error "Option -$OPTARG requires an argument"
            return 1
            ;;
        esac
    done
    shift $((OPTIND - 1))

    if [ "$#" -lt 1 ]; then
        ux_usage "cp_wdown" "<file1> [file2] ..." "Copy files from Windows Downloads to WSL"
        ux_info "Use -h for help"
        return 1
    fi

    # --- Get Windows Downloads path (robust) ---
    if [ -z "$src" ]; then
        # Windows programs write the OEM code page by default, not UTF-8 (#2744).
        local ps_cmd="[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding; (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path"
        local win_downloads=""

        # 1) pwsh.exe
        if command -v pwsh.exe >/dev/null 2>&1; then
            win_downloads=$(pwsh.exe -NoProfile -Command "$ps_cmd" 2>/dev/null | tr -d '\r')
        fi

        # 2) powershell.exe
        if [ -z "$win_downloads" ] && command -v powershell.exe >/dev/null 2>&1; then
            win_downloads=$(powershell.exe -NoProfile -Command "$ps_cmd" 2>/dev/null | tr -d '\r')
        fi

        # 3) cmd.exe USERPROFILE\Downloads
        if [ -z "$win_downloads" ] && command -v cmd.exe >/dev/null 2>&1; then
            local userprofile
            userprofile=$(cmd.exe /u /c "echo %USERPROFILE%" 2>/dev/null | iconv -f UTF-16LE -t UTF-8 | tr -d '\r')
            if [ -n "$userprofile" ]; then
                win_downloads="${userprofile}\\Downloads"
            fi
        fi

        if [ -z "$win_downloads" ]; then
            ux_error "Failed to locate Windows Downloads path"
            ux_info "Make sure pwsh.exe/powershell.exe or cmd.exe is available"
            return 1
        fi

        # Convert Windows path to WSL
        src=$(wslpath -u "$win_downloads") || {
            ux_error "wslpath conversion failed for: $win_downloads"
            return 1
        }
    fi

    mkdir -p "$dest" || {
        ux_error "Cannot create destination: $dest"
        return 1
    }

    local -a cp_opts=()
    ((recursive)) && cp_opts+=(-r)
    if ((force)); then cp_opts+=(-f); else cp_opts+=(-i); fi
    ((verbose)) && cp_opts+=(-v)

    ((verbose)) && {
        ux_info "Source (Windows): $src"
        ux_info "Destination     : $dest"
    }

    local any_copied=0 failed=0
    for arg in "$@"; do
        local pattern="$src/$arg"
        # An existing name such as "report[1].pdf" is a file, not a glob.
        if [ -e "$pattern" ]; then
            matches=("$pattern")
        else
            mapfile -t matches < <(compgen -G "$pattern")
        fi
        if [ "${#matches[@]}" -eq 0 ]; then
            ux_warning "No match: $pattern"
            failed=1
            continue
        fi
        for m in "${matches[@]}"; do
            if ((dryrun)); then
                echo cp "${cp_opts[@]}" -- "$m" "$dest/"
            elif cp "${cp_opts[@]}" -- "$m" "$dest/"; then
                any_copied=1
            else
                failed=1
            fi
        done
    done

    if ((dryrun)); then
        ux_info "[dry-run] No files were actually copied"
    elif ((any_copied)); then
        if ((verbose && !failed)); then ux_success "Done"; fi
    else
        ux_warning "Nothing copied"
        failed=1
    fi
    return "$failed"
}

# Only execute if run directly (not sourced)
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    cp_wdown "$@"
fi
