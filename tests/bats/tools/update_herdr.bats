#!/usr/bin/env bats
load '../test_helper'

setup() {
    setup_isolated_home
    export TOOL="$DOTFILES_ROOT/shell-common/tools/custom/update_herdr.sh"
    export UNINSTALL="$DOTFILES_ROOT/shell-common/tools/custom/uninstall_herdr.sh"
    mkdir -p "$HOME/.local/bin" "$HOME/bin"
    export PATH="$HOME/bin:/usr/bin:/bin"
    printf 'internal\n' > "$HOME/.dotfiles-setup-mode"
    cat > "$HOME/.local/bin/herdr" <<'SCRIPT'
#!/bin/sh
[ "$1" = update ] && { printf 'delegated\n'; exit; }
printf 'herdr 1.0.0\n'
SCRIPT
    chmod +x "$HOME/.local/bin/herdr"
    cat > "$HOME/bin/curl" <<'SCRIPT'
#!/bin/sh
[ "${FAIL_DOWNLOAD:-0}" = 1 ] && exit 1
while [ "$1" != -o ]; do shift; done
cp "$RELEASE" "$2"
SCRIPT
    chmod +x "$HOME/bin/curl"
    export RELEASE="$HOME/release"
    printf '#!/bin/sh\nprintf "herdr 2.0.0\\n"\n' > "$RELEASE"
}

teardown() { teardown_isolated_home; }

@test "internal update validates and replaces while backing up original" {
    run bash "$TOOL"
    assert_success
    run "$HOME/.local/bin/herdr" --version
    assert_output 'herdr 2.0.0'
    run "$HOME/.local/bin/herdr.bak-1.0.0" --version
    assert_output 'herdr 1.0.0'
}

@test "same version leaves binary untouched and creates no backup" {
    cp "$HOME/.local/bin/herdr" "$RELEASE"
    run bash "$TOOL"
    assert_success
    [ ! -e "$HOME/.local/bin/herdr.bak-1.0.0" ]
}

@test "failed or invalid downloads leave original and no backup" {
    run env FAIL_DOWNLOAD=1 bash "$TOOL"
    assert_failure
    assert_output --partial 'proxy exception'
    printf 'invalid binary\n' > "$RELEASE"
    run bash "$TOOL"
    assert_failure
    [ ! -e "$HOME/.local/bin/herdr.bak-1.0.0" ]
    run "$HOME/.local/bin/herdr" --version
    assert_output 'herdr 1.0.0'
}

@test "external delegates; session guard prevents update" {
    printf 'external\n' > "$HOME/.dotfiles-setup-mode"
    run bash "$TOOL"
    assert_success
    assert_output --partial delegated
    run env HERDR_PANE_ID=test bash "$TOOL"
    assert_failure
    assert_output --partial Detach
}

@test "uninstall removes binaries but retains config" {
    mkdir -p "$HOME/.config/herdr/plugins"
    touch "$HOME/.config/herdr/config.toml" "$HOME/.local/bin/herdr.bak-1.0.0"
    run bash "$UNINSTALL"
    assert_success
    [ ! -e "$HOME/.local/bin/herdr" ]
    [ ! -e "$HOME/.local/bin/herdr.bak-1.0.0" ]
    [ -e "$HOME/.config/herdr/config.toml" ]
    [ -d "$HOME/.config/herdr/plugins" ]
}

@test "external update finds a herdr installed elsewhere on PATH" {
    printf 'external\n' > "$HOME/.dotfiles-setup-mode"
    mv "$HOME/.local/bin/herdr" "$HOME/bin/herdr"
    run bash "$TOOL"
    assert_success
    assert_output --partial delegated
}

@test "uninstall rejects unknown options without removing binaries" {
    run bash "$UNINSTALL" --dry-run
    assert_failure
    [ -x "$HOME/.local/bin/herdr" ]
}
