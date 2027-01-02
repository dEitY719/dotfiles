#!/usr/bin/env bats
# tests/bats/tools/install_herdr.bats
# install_herdr.sh install-path routing and download-failure handling.

load '../test_helper'

TOOLS_DIR="${DOTFILES_ROOT}/shell-common/tools/custom"
INSTALL_HERDR_SCRIPT="${TOOLS_DIR}/install_herdr.sh"

setup() {
    setup_isolated_home
}

teardown() {
    teardown_isolated_home
}

run_herdr_tool() {
    run_sourced_tool_script "$TOOLS_DIR" "$INSTALL_HERDR_SCRIPT" "$1"
}

@test "herdr_install_method: internal and legacy numeric 2 both route to release" {
    run_herdr_tool '
        herdr_install_method internal
        herdr_install_method 2
    '
    assert_success
    assert_output "release
release"
}

@test "herdr_install_method: public/external, their legacy numbers and empty route to installer" {
    run_herdr_tool '
        herdr_install_method public
        herdr_install_method external
        herdr_install_method 1
        herdr_install_method 3
        herdr_install_method ""
    '
    assert_success
    assert_output "installer
installer
installer
installer
installer"
}

@test "herdr_setup_mode: trims whitespace and canonicalises legacy 2 to internal" {
    printf ' 2 \r\n' > "$HOME/.dotfiles-setup-mode"
    run_herdr_tool '
        printf "[%s]\n" "$(herdr_setup_mode)"
        herdr_install_method "$(herdr_setup_mode)"
    '
    assert_success
    assert_output "[internal]
release"
}

@test "herdr_setup_mode: falls back to public when the mode file is missing" {
    rm -f "$HOME/.dotfiles-setup-mode"
    run_herdr_tool '
        printf "[%s]\n" "$(herdr_setup_mode)"
        herdr_install_method "$(herdr_setup_mode)"
    '
    assert_success
    assert_output "[public]
installer"
}

@test "herdr_release_url: latest by default, pinned tag with HERDR_VERSION" {
    run_herdr_tool '
        herdr_release_url
        HERDR_VERSION=v0.9.0 herdr_release_url
    '
    assert_success
    assert_output "https://github.com/ogulcancelik/herdr/releases/latest/download/herdr-linux-x86_64
https://github.com/ogulcancelik/herdr/releases/download/v0.9.0/herdr-linux-x86_64"
}

@test "install_herdr_via_installer: download failure fails without running an installer" {
    run_herdr_tool '
        curl() { return 22; }
        bash() { echo "installer-ran"; }
        install_herdr_via_installer
    '
    assert_failure
    refute_output --partial "installer-ran"
}

@test "install_herdr_via_installer: delegates to the shared run_remote_installer helper" {
    run grep -F 'run_remote_installer "$HERDR_INSTALL_URL"' "$INSTALL_HERDR_SCRIPT"
    assert_success
    run grep -F 'curl -fsSL "$HERDR_INSTALL_URL"' "$INSTALL_HERDR_SCRIPT"
    assert_failure
    run grep -F 'sh "$installer"' "$INSTALL_HERDR_SCRIPT"
    assert_failure
}

@test "install_herdr.sh: verifies the install path, never command -v herdr" {
    run grep -F 'command -v herdr' "$INSTALL_HERDR_SCRIPT"
    assert_failure
    run grep -F 'verify_installed_binary "$HERDR_BIN"' "$INSTALL_HERDR_SCRIPT"
    assert_success
}

@test "install_herdr_via_release: installs the downloaded binary executable" {
    run_herdr_tool '
        uname() { [ "$1" = "-s" ] && echo Linux || echo x86_64; }
        curl() {
            while [ $# -gt 0 ]; do [ "$1" = "-o" ] && printf "bin" > "$2"; shift; done
        }
        install_herdr_via_release && [ -x "$HOME/.local/bin/herdr" ] && echo ok
    '
    assert_success
    assert_output "ok"
}

# --- follow-ups (#2728): the whole script against an isolated root + HOME ---

# curl "downloads" an installer that writes a fake herdr into ~/.local/bin.
# That dir is not on PATH, as in a shell that started before the install.
_followup_sandbox() {
    setup_isolated_dotfiles_root
    STUB_BIN="$HOME/stub-bin"
    export CALLS="$HOME/calls.log"
    : >"$CALLS"
    mkdir -p "$STUB_BIN" "$DOTFILES_ROOT/herdr"
    cat >"$HOME/installer.sh" <<'EOF'
mkdir -p "$HOME/.local/bin"
cat >"$HOME/.local/bin/herdr" <<'STUB'
#!/bin/sh
echo "herdr $*" >>"$CALLS"
case "$1 $2" in
"--version ") echo "herdr 0.0.0" ;;
"integration install")
    mkdir -p "$CLAUDE_CONFIG_DIR/hooks"
    echo "#!/bin/sh" >"$CLAUDE_CONFIG_DIR/hooks/herdr-agent-state.sh"
    echo '{"herdrEdit": true}' >"$CLAUDE_CONFIG_DIR/settings.json"
    chmod +x "$CLAUDE_CONFIG_DIR/hooks/herdr-agent-state.sh"
    ;;
esac
STUB
chmod +x "$HOME/.local/bin/herdr"
EOF
    cat >"$STUB_BIN/curl" <<'EOF'
#!/bin/sh
echo "curl $*" >>"$CALLS"
[ -z "$CURL_FAIL" ] || exit 22
while [ $# -gt 0 ]; do [ "$1" = "-o" ] && cp "$HOME/installer.sh" "$2"; shift; done
EOF
    chmod +x "$STUB_BIN/curl"
}

_stub_followups() {
    local s
    for s in herdr claude; do
        printf '#!/bin/bash\necho "%s-setup" >>"$CALLS"\n%s\n' "$s" "${1:-}" >"$DOTFILES_ROOT/$s/setup.sh"
    done
}

_run_install() {
    run env -u DOTFILES_TEST_MODE "$@" PATH="$STUB_BIN:/usr/bin:/bin" TERM=dumb HERDR_SKIP_TOOLS=1 \
        bash "$DOTFILES_ROOT/shell-common/tools/custom/install_herdr.sh"
}

@test "#2728 AC-3: one herdr-install leaves binary, three plugins and every account's hook" {
    command -v jq >/dev/null || skip "jq not installed"
    _followup_sandbox
    cp "$_BATS_REAL_DOTFILES_ROOT"/herdr/{setup.sh,config.toml,plugins.conf,tools.conf} "$DOTFILES_ROOT/herdr/"
    _run_install
    assert_success
    [ -x "$HOME/.local/bin/herdr" ]
    run grep -c '^herdr plugin install ' "$CALLS"
    assert_output "3"
    local acct
    for acct in personal work work1; do
        [ -x "$HOME/.claude-$acct/hooks/herdr-agent-state.sh" ]
        # F-2: the SSOT copy ran after the hook install and replaced herdr's edit.
        run jq -r 'has("herdrEdit"), has("hooks")' "$HOME/.claude-$acct/settings.json"
        assert_output "false
true"
    done
}

@test "#2728 F-1: an already installed herdr skips the download but still runs both follow-ups" {
    _followup_sandbox
    _stub_followups
    bash "$HOME/installer.sh"
    _run_install
    assert_success
    assert_output --partial "already installed"
    run grep -v '^herdr --version' "$CALLS"
    assert_output "herdr-setup
claude-setup"
}

@test "#2728 F-1: a failed follow-up warns, the other one still runs and the install succeeds" {
    _followup_sandbox
    _stub_followups 'exit 1'
    _run_install
    assert_success
    assert_output --partial "herdr/setup.sh did not finish"
    assert_output --partial "claude/setup.sh did not finish"
    grep -qx "claude-setup" "$CALLS"
}

@test "#2728: unmigrated ~/.claude data is reported instead of passing as a finished install" {
    _followup_sandbox
    printf '#!/bin/bash\n' >"$DOTFILES_ROOT/herdr/setup.sh"
    mkdir -p "$HOME/.claude/projects/some-project"
    _run_install
    assert_success
    assert_output --partial "claude-accounts migrate"
    assert_output --partial "claude/setup.sh did not finish"
}

@test "#2728 AC-4: a failed install runs no follow-up" {
    _followup_sandbox
    _stub_followups
    _run_install CURL_FAIL=1
    assert_failure
    assert_output --partial "herdr install failed"
    # Downloaded, but the binary does not run.
    echo 'mkdir -p "$HOME/.local/bin"; printf "#!/bin/sh\nexit 1\n" >"$HOME/.local/bin/herdr"; chmod +x "$HOME/.local/bin/herdr"' >"$HOME/installer.sh"
    _run_install
    assert_failure
    assert_output --partial "does not run"
    run grep -- '-setup' "$CALLS"
    assert_output ""
}

@test "#2728 F-1: from a linked worktree the main worktree's scripts run (#589)" {
    _followup_sandbox
    _stub_followups 'echo "$0 $SHELL_COMMON" >>"$CALLS"'
    local main="$DOTFILES_ROOT"
    git -C "$main" init -q
    git -C "$main" add -A
    git -C "$main" -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null commit -qm init
    git -C "$main" worktree add -q "$HOME/wt"
    DOTFILES_ROOT="$HOME/wt"
    unset DOTFILES_ROOT_NO_CANONICALIZE
    _run_install
    assert_success
    grep -qxF "$main/herdr/setup.sh $main/shell-common" "$CALLS"
    grep -qxF "$main/claude/setup.sh $main/shell-common" "$CALLS"
}
