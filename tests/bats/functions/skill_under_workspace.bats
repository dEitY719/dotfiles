#!/usr/bin/env bats
# tests/bats/functions/skill_under_workspace.bats
# Cover _skill_under_workspace (shell-common/lib/skill_sources.sh), the
# one "does this link point into the workspace?" rule shared by
# scripts/setup-skills-ssot.sh (skill_source_is_managed) and the Claude Code
# account skills lib (prune / link --list / link fan-out skip) — issue #2147.

load '../test_helper'

setup() {
    setup_isolated_home
    WS="$TEST_TEMP_HOME/workspace"
    mkdir -p "$WS/repo/skills/one"
    ln -s "$WS" "$TEST_TEMP_HOME/ws-link"
    # shellcheck source=/dev/null
    source "${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/skill_sources.sh"
}

teardown() {
    teardown_isolated_home
}

@test "path under the default root (WORKSPACE_ROOT) is inside" {
    WORKSPACE_ROOT="$WS" run _skill_under_workspace "$WS/repo/skills/one"
    assert_success
}

@test "path under the resolved spelling of a symlinked root is inside" {
    WORKSPACE_ROOT="$TEST_TEMP_HOME/ws-link" run _skill_under_workspace "$WS/repo/skills/one"
    assert_success
}

@test "path outside the root, the root itself and an empty path are outside" {
    WORKSPACE_ROOT="$WS" run _skill_under_workspace "$TEST_TEMP_HOME/other/one"
    assert_failure
    WORKSPACE_ROOT="$WS" run _skill_under_workspace "$WS"
    assert_failure
    WORKSPACE_ROOT="$WS" run _skill_under_workspace ""
    assert_failure
}

@test "no usable root (missing or too broad) means nothing is inside" {
    WORKSPACE_ROOT="$TEST_TEMP_HOME/missing" run _skill_under_workspace "$TEST_TEMP_HOME/missing/x"
    assert_failure
    WORKSPACE_ROOT="$HOME" run _skill_under_workspace "$HOME/x"
    assert_failure
}

@test "explicit root and real-root arguments skip the lookup" {
    WORKSPACE_ROOT="$TEST_TEMP_HOME/missing" run _skill_under_workspace "$WS/a" "$WS"
    assert_success
    run _skill_under_workspace "/real/a" "/raw" "/real"
    assert_success
    run _skill_under_workspace "/elsewhere/a" "/raw" "/real"
    assert_failure
}

@test "default root: pre-monorepo layout keeps ~/para/project/skills (#2533 F-3)" {
    mkdir -p "$HOME/para/project/skills/repo/skills/one"
    run _skill_workspace_root
    assert_success
    assert_output "$HOME/para/project/skills"
}

@test "default root: monorepo layout uses ~/para/project/skills/plugins (#2533 F-3)" {
    mkdir -p "$HOME/para/project/skills/plugins/repo/skills/one"
    run _skill_workspace_root
    assert_success
    assert_output "$HOME/para/project/skills/plugins"
    # An explicit WORKSPACE_ROOT still wins, and the breadth guard still holds.
    WORKSPACE_ROOT="$WS" run _skill_workspace_root
    assert_output "$WS"
    WORKSPACE_ROOT="$HOME" run _skill_workspace_root
    assert_failure
}

@test "monorepo root: a pre-switch link one level above plugins/ is inside (#2533 F-4)" {
    local mono="$TEST_TEMP_HOME/mono"
    mkdir -p "$mono/plugins/repo/skills/one"
    # Without a clone at the parent, a */plugins root never widens.
    run _skill_under_workspace "$mono/repo/skills/one" "$mono/plugins"
    assert_failure
    mkdir "$mono/.git"
    run _skill_under_workspace "$mono/repo/skills/one" "$mono/plugins"
    assert_success
    run _skill_under_workspace "$TEST_TEMP_HOME/other/repo/skills/one" "$mono/plugins"
    assert_failure
    # A plugins/ root directly under $HOME never widens to all of $HOME.
    run _skill_under_workspace "$HOME/x/skills/one" "$HOME/plugins"
    assert_failure
}

@test "monorepo root: nested clones beside plugins/ are still sources (#2533)" {
    local mono="$TEST_TEMP_HOME/mono" d
    for d in plugins/repo extra/.git plain; do mkdir -p "$mono/$d"; done
    for d in plugins/repo extra plain; do
        mkdir -p "$mono/$d/skills/one"
        touch "$mono/$d/skills/one/SKILL.md"
    done
    mkdir "$mono/.git"
    run _skill_workspace_dirs "$mono/plugins"
    assert_output "$mono/plugins/repo/skills/one
$mono/extra/skills/one"
}

@test "the rule has one definition: no per-consumer copy remains" {
    run grep -rn '_claude_under_workspace' \
        "${_BATS_REAL_DOTFILES_ROOT}/shell-common" "${_BATS_REAL_DOTFILES_ROOT}/scripts"
    assert_failure
    run grep -c '_skill_under_workspace' "${_BATS_REAL_DOTFILES_ROOT}/scripts/setup-skills-ssot.sh"
    assert_success
}
