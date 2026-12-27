#!/usr/bin/env bats
# tests/bats/tools/claude_allow_clean.bats
# Target selection of claude-allow-clean (#2634).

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

@test "claude-allow-clean help does not mention a global fallback" {
    run bash "$TOOL" --help
    assert_success
    refute_output --partial "fallback"
}
