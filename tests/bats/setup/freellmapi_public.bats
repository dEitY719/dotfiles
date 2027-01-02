#!/usr/bin/env bats
# tests/bats/setup/freellmapi_public.bats
# FreeLLMAPI on public PCs (#2746): OpenCode local file, Hermes named provider.

load '../test_helper'

setup() {
    setup_isolated_home
    TARGET="$HOME/.config/opencode/opencode.json"
    EXTERNAL="${_BATS_REAL_DOTFILES_ROOT}/opencode/opencode.json.external"
    mkdir -p "$(dirname "$TARGET")"
}

teardown() {
    teardown_isolated_home
}

public_setup() {
    run bash --noprofile --norc -c "
        cd '${_BATS_REAL_DOTFILES_ROOT}/shell-common'
        . ./setup.sh
        setup_opencode_config public
    "
    assert_success
}

providers() {
    jq -r '.provider | keys | join(",")' "$TARGET"
}

register_key() {
    mkdir -p "$HOME/.config/freellmapi"
    printf 'FREELLMAPI_API_KEY=fake-key-2746\n' >"$HOME/.config/freellmapi/env"
}

@test "fragment matches the freellmapi block of the external template" {
    [ "$(jq -cS .provider.freellmapi "${_BATS_REAL_DOTFILES_ROOT}/opencode/freellmapi.provider.json")" = \
        "$(jq -cS .provider.freellmapi "$EXTERNAL")" ]
}

@test "public: clean HOME gets a 0600 real file with freellmapi and no key" {
    register_key
    public_setup
    [ ! -L "$TARGET" ]
    [ "$(stat -c %a "$TARGET")" = 600 ]
    [ "$(providers)" = freellmapi ]
    refute grep -qE 'apiKey|fake-key' "$TARGET"
}

@test "public: user providers and default model survive, second run is a no-op" {
    printf '{"model":"mine/m","provider":{"mine":{"name":"M"}}}\n' >"$TARGET"
    public_setup
    [ "$(providers)" = "freellmapi,mine" ]
    [ "$(jq -r .model "$TARGET")" = mine/m ]
    cp "$TARGET" "$HOME/first"
    public_setup
    cmp "$TARGET" "$HOME/first"
}

@test "public: existing freellmapi and broken JSON are left byte-identical" {
    for body in '{"provider":{"freellmapi":{"name":"mine"}}}' '{ // not json'; do
        printf '%s\n' "$body" >"$TARGET"
        public_setup
        [ "$(cat "$TARGET")" = "$body" ]
    done
    assert_output --partial "left unchanged"
}

@test "public: FREELLMAPI_BASE_URL is applied to the new provider" {
    register_key
    echo 'FREELLMAPI_BASE_URL=http://other.invalid/v1' >>"$HOME/.config/freellmapi/env"
    public_setup
    [ "$(jq -r .provider.freellmapi.options.baseURL "$TARGET")" = http://other.invalid/v1 ]
}

@test "public: external symlink becomes a real file, tracked file untouched" {
    before=$(sha256sum "$EXTERNAL")
    printf '{"provider":{"mine":{}}}\n' >"$TARGET.backup"
    ln -s "$EXTERNAL" "$TARGET"
    public_setup
    [ ! -L "$TARGET" ]
    [ "$(providers)" = "freellmapi,mine" ]
    [ "$(sha256sum "$EXTERNAL")" = "$before" ]
}

@test "public: internal render is moved aside, even when the backup is one too" {
    cp "${_BATS_REAL_DOTFILES_ROOT}/opencode/opencode.json.internal" "$TARGET"
    cp "$TARGET" "$TARGET.backup"
    cp "$TARGET" "$HOME/internal"
    public_setup
    [ "$(providers)" = freellmapi ]
    cmp "$TARGET.internal-backup" "$HOME/internal"
}

@test "internal: an untouched public file is replaced by the internal config" {
    public_setup
    run bash --noprofile --norc -c "
        cd '${_BATS_REAL_DOTFILES_ROOT}/shell-common'
        . ./setup.sh
        setup_opencode_config internal </dev/null
    "
    assert_success
    refute_output --partial "Preserved customised"
    [ "$(providers)" != freellmapi ]
}

@test "install-opencode public path writes the same config as setup" {
    public_setup
    mv "$TARGET" "$HOME/from-setup"
    local tools="${_BATS_REAL_DOTFILES_ROOT}/shell-common/tools/custom"
    run_sourced_tool_script "$tools" "$tools/install_opencode.sh" generate_public_config
    assert_success
    cmp "$TARGET" "$HOME/from-setup"
}

# --- Hermes -----------------------------------------------------------------

# Fake hermes: logs every set; get succeeds only for a key already set.
hermes_run() {
    mkdir -p "$HOME/stub"
    cat >"$HOME/stub/hermes" <<'EOF'
#!/bin/sh
[ "$2" = get ] && { grep -q "^$3=" "$HOME/hermes-set.log" 2>/dev/null; exit; }
echo "$3=$4" >>"$HOME/hermes-set.log"
EOF
    chmod +x "$HOME/stub/hermes"
    run env PATH="$HOME/stub:/usr/bin:/bin" bash "${_BATS_REAL_DOTFILES_ROOT}/hermes/freellmapi.sh" "$@"
}

@test "hermes: without a key file nothing is set, inherited key ignored" {
    export FREELLMAPI_API_KEY=inherited
    hermes_run add
    assert_success
    assert_output --partial "skipped"
    [ ! -e "$HOME/hermes-set.log" ]
}

@test "hermes: add sets only providers.freellmapi and never prints the key" {
    register_key
    hermes_run add
    assert_success
    refute_output --partial fake-key-2746
    grep -qx "providers.freellmapi.api_key=fake-key-2746" "$HOME/hermes-set.log"
    grep -qx "providers.freellmapi.base_url=http://localhost:3002/v1" "$HOME/hermes-set.log"
    refute grep -q '^model\.' "$HOME/hermes-set.log"
}

@test "hermes: default sets provider, model, base_url and api_key" {
    register_key
    hermes_run default
    assert_success
    refute_output --partial fake-key-2746
    [ "$(cut -d= -f1 "$HOME/hermes-set.log" | tr '\n' ' ')" = \
        "model.provider model.default model.base_url model.api_key " ]
}
