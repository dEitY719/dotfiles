#!/usr/bin/env bats
# tests/bats/setup/registry_config_modes.bats
# Characterization of the mode-switched package-registry config setup in
# shell-common/setup.sh (npm / bun / uv / pip / cargo / nuget) across all
# three modes (internal / external / public). Pins behavior before the
# table-driven refactor so it stays identical. Fake values only.

load '../test_helper'

setup() {
    setup_isolated_home
    FX="$TEST_TEMP_HOME/dotfiles"
    mkdir -p "$FX/shell-common/tools/ux_lib" "$FX/shell-common/env" \
        "$FX/npm" "$FX/bun" "$FX/pip" "$FX/cargo" "$FX/nuget"
    cp "$_BATS_REAL_DOTFILES_ROOT/shell-common/tools/ux_lib/ux_lib.sh" "$FX/shell-common/tools/ux_lib/"
    cp "$_BATS_REAL_DOTFILES_ROOT/shell-common/setup.sh" "$FX/shell-common/"
    copy_setup_lib "$FX/shell-common"
    for f in npm/npmrc.internal npm/npmrc.external npm/npmrc.public \
        bun/bunfig.toml.internal bun/bunfig.toml.external \
        pip/pip.conf.internal pip/pip.conf.external cargo/config.toml.internal \
        nuget/NuGet.Config.internal; do
        printf 'registry=https://registry.corp-fake.test/%s\n' "$f" >"$FX/$f"
    done
    NUGET1="$HOME/.nuget/NuGet/NuGet.Config"
    NUGET2="$HOME/.config/NuGet/NuGet.Config"
}

teardown() {
    teardown_isolated_home
}

run_setup_fn() {
    run bash --noprofile --norc -c "
        set -e
        cd '$FX/shell-common'
        . './setup.sh'
        $*
    "
}

# --- nuget ------------------------------------------------------------------

@test "nuget internal: links both NuGet.Config paths to the tracked file" {
    run_setup_fn "setup_nuget_config internal"
    assert_success
    assert_output --partial "Created symlinks: NuGet.Config → nuget/NuGet.Config.internal"
    assert_output --partial "Using: internal Nexus proxy for NuGet"
    [ "$(readlink "$NUGET1")" = "$FX/nuget/NuGet.Config.internal" ]
    [ "$(readlink "$NUGET2")" = "$FX/nuget/NuGet.Config.internal" ]
}

@test "nuget internal: prefers NuGet.Config.internal.local when present" {
    printf 'real\n' >"$FX/nuget/NuGet.Config.internal.local"
    run_setup_fn "setup_nuget_config internal"
    assert_success
    [ "$(readlink "$NUGET1")" = "$FX/nuget/NuGet.Config.internal.local" ]
    [ "$(readlink "$NUGET2")" = "$FX/nuget/NuGet.Config.internal.local" ]
}

@test "nuget internal: backs up a user file and is idempotent on rerun" {
    mkdir -p "$(dirname "$NUGET1")"
    printf 'user\n' >"$NUGET1"
    run_setup_fn "setup_nuget_config internal"
    assert_success
    [ "$(cat "$NUGET1.backup")" = "user" ]
    snapshot="$(cd "$HOME" && find . -printf '%y %p %l\n' | sort)"
    run_setup_fn "setup_nuget_config internal"
    assert_success
    [ "$(cd "$HOME" && find . -printf '%y %p %l\n' | sort)" = "$snapshot" ]
}

@test "nuget external/public: restore user backup, create no dirs when absent" {
    for mode in external public; do
        run_setup_fn "setup_nuget_config $mode"
        assert_success
        assert_output --partial "NuGet config restored to defaults"
        [ ! -e "$HOME/.nuget" ]
        [ ! -e "$HOME/.config/NuGet" ]
    done
    mkdir -p "$(dirname "$NUGET1")"
    printf 'user\n' >"$NUGET1"
    run_setup_fn "setup_nuget_config internal; setup_nuget_config external"
    assert_success
    [ ! -L "$NUGET1" ]
    [ "$(cat "$NUGET1")" = "user" ]
    [ ! -e "$NUGET2" ]
}

# --- single-target configs: external / public modes -------------------------

@test "npm: external and public link their tracked files" {
    run_setup_fn "setup_npm_config external"
    assert_success
    [ "$(readlink "$HOME/.npmrc")" = "$FX/npm/npmrc.external" ]
    run_setup_fn "setup_npm_config public"
    assert_success
    assert_output --partial "Created symlink: ~/.npmrc → npm/npmrc.public"
    [ "$(readlink "$HOME/.npmrc")" = "$FX/npm/npmrc.public" ]
}

@test "bun: external links, public restores the backup" {
    printf 'user\n' >"$HOME/.bunfig.toml"
    run_setup_fn "setup_bun_config external"
    assert_success
    [ "$(readlink "$HOME/.bunfig.toml")" = "$FX/bun/bunfig.toml.external" ]
    run_setup_fn "setup_bun_config public"
    assert_success
    [ "$(cat "$HOME/.bunfig.toml")" = "user" ]
}

# uv settings come from env/uv.sh (#2495): setup only clears links it once made.
@test "uv: every mode removes a leftover dotfiles link and deploys nothing" {
    mkdir -p "$HOME/.config/uv"
    for mode in internal external public; do
        for src in uv.toml.internal uv.toml.internal.local; do
            ln -s "$FX/uv/$src" "$HOME/.config/uv/uv.toml" # dangling: the source left git
            run_setup_fn "setup_uv_config $mode"
            assert_success
            [ ! -L "$HOME/.config/uv/uv.toml" ]
            [ ! -e "$HOME/.config/uv/uv.toml" ]
        done
    done
}

@test "uv: internal keeps a live link until the registry URL is set" {
    mkdir -p "$HOME/.config/uv" "$FX/uv"
    printf 'real\n' >"$FX/uv/uv.toml.internal.local"
    ln -s "$FX/uv/uv.toml.internal.local" "$HOME/.config/uv/uv.toml"
    run_setup_fn "setup_uv_config internal"
    assert_success
    assert_output --partial "Set DOTFILES_UV_EXTRA_INDEX_URL"
    [ -L "$HOME/.config/uv/uv.toml" ]
    printf 'export DOTFILES_UV_EXTRA_INDEX_URL="https://registry.corp-fake.test/simple"\n' \
        >"$FX/shell-common/env/internal.local.sh"
    run_setup_fn "setup_uv_config internal"
    assert_success
    refute_output --partial "Set DOTFILES_UV_EXTRA_INDEX_URL"
    [ ! -L "$HOME/.config/uv/uv.toml" ]
}

@test "uv: removing the link restores the user's backup" {
    mkdir -p "$HOME/.config/uv"
    printf 'user\n' >"$HOME/.config/uv/uv.toml.backup"
    ln -s "$FX/uv/uv.toml.internal" "$HOME/.config/uv/uv.toml"
    run_setup_fn "setup_uv_config external"
    assert_success
    [ ! -L "$HOME/.config/uv/uv.toml" ]
    [ "$(cat "$HOME/.config/uv/uv.toml")" = "user" ]
}

@test "uv: a user's regular file or own symlink is left alone in every mode" {
    mkdir -p "$HOME/.config/uv"
    printf 'user\n' >"$HOME/.config/uv/uv.toml"
    printf 'mine\n' >"$HOME/my-uv.toml"
    for mode in internal external public; do
        run_setup_fn "setup_uv_config $mode"
        assert_success
        [ "$(cat "$HOME/.config/uv/uv.toml")" = "user" ]
    done
    ln -sfn "$HOME/my-uv.toml" "$HOME/.config/uv/uv.toml"
    run_setup_fn "setup_uv_config external"
    assert_success
    [ "$(readlink "$HOME/.config/uv/uv.toml")" = "$HOME/my-uv.toml" ]
}

@test "pip: external and public both link pip.conf.external" {
    for mode in external public; do
        run_setup_fn "setup_pip_config $mode"
        assert_success
        assert_output --partial "Created symlink: ~/.config/pip/pip.conf → pip/pip.conf.external"
        [ "$(readlink "$HOME/.config/pip/pip.conf")" = "$FX/pip/pip.conf.external" ]
    done
}

@test "cargo: internal then public restores the user config" {
    mkdir -p "$HOME/.cargo"
    printf 'user\n' >"$HOME/.cargo/config.toml"
    run_setup_fn "setup_cargo_config internal"
    assert_success
    assert_output --partial "Created symlink: ~/.cargo/config.toml → cargo/config.toml.internal"
    run_setup_fn "setup_cargo_config public"
    assert_success
    [ ! -L "$HOME/.cargo/config.toml" ]
    [ "$(cat "$HOME/.cargo/config.toml")" = "user" ]
}

# #2140: main() is one loop over SETUP_REGISTRY_TOOLS — a new manager is one
# word plus its setup_<name>_config, called in every mode.
@test "SETUP_REGISTRY_TOOLS: one added word is called in all three modes" {
    for m in public internal external; do
        run bash --noprofile --norc -c "
            cd '$FX/shell-common'
            . './setup.sh'
            _pre_$m() { :; }
            for t in \$SETUP_REGISTRY_TOOLS; do eval \"setup_\${t}_config() { :; }\"; done
            SETUP_REGISTRY_TOOLS=\"\$SETUP_REGISTRY_TOOLS fakemgr\"
            setup_fakemgr_config() { echo \"fakemgr called: \$1\"; }
            main --mode $m
        " </dev/null
        assert_success
        assert_output --partial "fakemgr called: $m"
    done
}
