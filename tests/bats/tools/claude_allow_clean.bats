#!/usr/bin/env bats
# tests/bats/tools/claude_allow_clean.bats
# Target selection and write-back of claude-allow-clean (#2634).

load '../test_helper'

TOOL="${DOTFILES_ROOT}/shell-common/tools/custom/claude_allow_clean.sh"
JUNK='{"permissions":{"allow":["Bash(ls:*)","Bash(})"]}}'

setup() {
    setup_isolated_home
    mkdir -p "${HOME}/.claude" "${HOME}/work"
    printf '%s\n' "$JUNK" >"${HOME}/.claude/settings.local.json"
    cd "${HOME}/work" || return 1
}

teardown() {
    cd / || true
    teardown_isolated_home
}

# Claude Code never reads the account-dir file (#2493), so it is not a target.
@test "claude-allow-clean outside a git repo ignores the account-dir file" {
    run bash "$TOOL"
    assert_failure
    assert_output --partial "No .claude/settings.local.json found"
    refute_output --partial "~/.claude/settings.local.json"
    [ "$(cat "${HOME}/.claude/settings.local.json")" = "$JUNK" ]
}

@test "claude-allow-clean in a git repo without the file ignores the account-dir file" {
    git init -q .
    run bash "$TOOL"
    assert_failure
    assert_output --partial "No .claude/settings.local.json found"
    [ "$(cat "${HOME}/.claude/settings.local.json")" = "$JUNK" ]
}

@test "claude-allow-clean auto-detects the git root file" {
    git init -q .
    mkdir -p .claude sub
    printf '%s\n' "$JUNK" >.claude/settings.local.json
    cd sub
    run bash "$TOOL"
    assert_success
    run jq -c '.permissions.allow' ../.claude/settings.local.json
    assert_output '["Bash(ls:*)"]'
}

@test "claude-allow-clean cleans an explicit path outside a git repo" {
    run bash "$TOOL" "${HOME}/.claude/settings.local.json"
    assert_success
    run jq -c '.permissions.allow' "${HOME}/.claude/settings.local.json"
    assert_output '["Bash(ls:*)"]'
}

@test "claude-allow-clean keeps a symlinked target and valid tool rules" {
    printf '%s\n' '{"permissions":{"allow":["Glob","PowerShell(ls)","LSP","mcp__x__y","} EOF","Bash(})"]}}' >real.json
    chmod 640 real.json
    ln -s real.json link.json
    run bash "$TOOL" link.json
    assert_success
    [ -L link.json ]
    run jq -c '.permissions.allow' real.json
    assert_output '["Glob","PowerShell(ls)","LSP","mcp__x__y"]'
    [ -n "$(find real.json -perm 640)" ]
    [ "$(find . -name 'real.json*' | wc -l)" -eq 1 ]
}

@test "claude-allow-clean fails when the target cannot be written" {
    [ "$(id -u)" -ne 0 ] || skip "root ignores directory permissions"
    mkdir ro
    printf '%s\n' "$JUNK" >ro/settings.json
    chmod 555 ro
    run bash "$TOOL" ro/settings.json
    chmod 755 ro
    assert_failure
    assert_output --partial "Failed to write"
    [ "$(cat ro/settings.json)" = "$JUNK" ]
}

@test "claude-allow-clean dry-run lists a multi-line entry on one line" {
    printf '%s\n' '{"permissions":{"allow":["Bash(a\nb)"]}}' >multi.json
    run bash "$TOOL" --dry-run multi.json
    assert_success
    assert_line 'Bash(a\nb)'
}

@test "claude-allow-clean help does not mention a global fallback" {
    run bash "$TOOL" --help
    assert_success
    refute_output --partial "fallback"
}
