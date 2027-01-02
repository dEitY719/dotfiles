#!/usr/bin/env bats
# tests/bats/setup/node_setup.bats
# Coverage for node/setup.sh (issue #2747): mise installs node only when the PC
# has none. mise is a stub, so nothing is downloaded.

load '../test_helper'

NODE_SETUP="${_BATS_REAL_DOTFILES_ROOT}/node/setup.sh"

setup() {
    setup_isolated_home
    unset MISE_DATA_DIR XDG_DATA_HOME NVM_DIR STUB_PIN
    export TRACE="$BATS_TEST_TMPDIR/trace"
    : >"$TRACE"
    STUB_BIN="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$STUB_BIN"
    # Only these tools: a node in /usr/bin must not satisfy `command -v node`.
    local t
    for t in bash sh env dirname mkdir chmod cat grep sed tput find mktemp sleep rm; do
        ln -s "$(command -v "$t")" "$STUB_BIN/$t"
    done
    # An install leaves a node shim behind, like the real one. `ls -g` prints
    # the global pin ($STUB_PIN) and is not traced.
    cat >"$STUB_BIN/mise" <<'EOF'
#!/bin/sh
if [ "$1" = ls ]; then
    printf '%s' "${STUB_PIN-}"
    exit 0
fi
echo "mise $* in $PWD" >>"$TRACE"
mkdir -p "$HOME/.local/share/mise/shims"
printf '#!/bin/sh\n' >"$HOME/.local/share/mise/shims/node"
chmod +x "$HOME/.local/share/mise/shims/node"
EOF
    chmod +x "$STUB_BIN/mise"
    ORIG_PATH="$PATH"
    export PATH="$STUB_BIN"
}

teardown() {
    export PATH="$ORIG_PATH"
    teardown_isolated_home
}

@test "#2747 AC-1: without node, mise installs node@lts from \$HOME; a re-run does nothing" {
    run_module_setup node
    assert_equal "$(<"$TRACE")" "mise use -g node@lts in $HOME"
}

@test "#2747 AC-2: node on PATH means mise is not called" {
    printf '#!/bin/sh\n' >"$STUB_BIN/node"
    chmod +x "$STUB_BIN/node"
    run bash "$NODE_SETUP"
    assert_success
    assert [ ! -s "$TRACE" ]
}

@test "#2747 AC-2: an nvm install means mise is not called" {
    mkdir -p "$HOME/.nvm/versions/node/v24.0.0"
    run bash "$NODE_SETUP"
    assert_success
    assert_output --partial "only under nvm"
    assert [ ! -s "$TRACE" ]
}

@test "#2747 AC-2: an nvm install under a custom NVM_DIR counts" {
    export NVM_DIR="$HOME/tools/nvm"
    mkdir -p "$NVM_DIR/versions/node/v24.0.0"
    run bash "$NODE_SETUP"
    assert_success
    assert [ ! -s "$TRACE" ]
}

@test "#2747: a mise shim that cannot run is not an install" {
    mkdir -p "$HOME/.local/share/mise/shims"
    printf '#!/bin/sh\nexit 1\n' >"$HOME/.local/share/mise/shims/node"
    chmod +x "$HOME/.local/share/mise/shims/node"
    run bash "$NODE_SETUP"
    assert_success
    grep -q "use -g node@lts" "$TRACE"
}

@test "#2747: a missing global pin is installed, not replaced" {
    export STUB_PIN="node 20 (missing)"
    run bash "$NODE_SETUP"
    assert_success
    assert_equal "$(<"$TRACE")" "mise install node in $HOME"
}

@test "#2747 AC-2: an empty nvm versions dir is not an install" {
    mkdir -p "$HOME/.nvm/versions/node"
    run bash "$NODE_SETUP"
    assert_success
    grep -q "use -g node@lts" "$TRACE"
}

@test "#2747 AC-3: no mise warns with the manual command and exits 0" {
    rm "$STUB_BIN/mise"
    run bash "$NODE_SETUP"
    assert_success
    assert_output --partial "mise use -g node@lts"
}

@test "#2747 AC-3: a failed install warns and exits 0" {
    printf '#!/bin/sh\nexit 1\n' >"$STUB_BIN/mise"
    run bash "$NODE_SETUP"
    assert_success
    assert_output --partial "install failed"
}
