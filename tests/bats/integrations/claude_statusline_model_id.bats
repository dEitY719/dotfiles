#!/usr/bin/env bats
# tests/bats/integrations/claude_statusline_model_id.bats
#
# claude/statusline-command.sh (#2542): the model segment appends the full
# `.model.id` in parentheses when it does not start with "claude", so the
# onprem and aws wrappers (same display name, different backend) can be told
# apart. A "claude*" id, an absent id, or an absent display_name keeps the
# old rendering.

load '../test_helper'

setup() {
    # Neutral $HOME: see claude_statusline_effort.bats setup().
    setup_isolated_home
    STATUSLINE="${DOTFILES_ROOT}/claude/statusline-command.sh"
}

teardown() {
    teardown_isolated_home
}

@test "statusline model id: non-claude id is appended in parentheses" {
    _render_plain '{"model":{"id":"Qwen3.8-27B","display_name":"Sonnet 5.5"}}'
    assert_success
    assert_output --partial '🎼 Sonnet 5.5(Qwen3.8-27B) ┊'
}

@test "statusline model id: the appended id never changes the emoji" {
    # The id names another family; the glyph must still follow display_name.
    _render_plain '{"model":{"id":"Haiku-distill-7B","display_name":"Opus 5.5"}}'
    assert_success
    assert_output --partial '🎭 Opus 5.5(Haiku-distill-7B) ┊'
}

@test "statusline model id: claude-* id renders display name only" {
    _render_plain '{"model":{"id":"claude-sonnet-5-5","display_name":"Sonnet 5.5"}}'
    assert_success
    assert_output --partial '🎼 Sonnet 5.5 ┊'
}

@test "statusline model id: claudecode-* gateway id renders display name only" {
    _render_plain '{"model":{"id":"claudecode-sonnet-5.5[1m]","display_name":"Sonnet 5.5"}}'
    assert_success
    assert_output --partial '🎼 Sonnet 5.5 ┊'
}

@test "statusline model id: absent id keeps display name fallback" {
    _render_plain '{"model":{"display_name":"Haiku 4.5"}}'
    assert_success
    assert_output --partial '🐰 Haiku 4.5 ┊'
}

@test "statusline model id: display_name equal to the id is not repeated" {
    _render_plain '{"model":{"id":"Qwen3.8-27B","display_name":"Qwen3.8-27B"}}'
    assert_success
    assert_output --partial '🧠 Qwen3.8-27B ┊'
    refute_output --partial 'Qwen3.8-27B('
}

@test "statusline model id: absent display_name shows the id once, no parentheses" {
    _render_plain '{"model":{"id":"Qwen3.8-27B"}}'
    assert_success
    assert_output --partial '🧠 Qwen3.8-27B ┊'
    refute_output --partial 'Qwen3.8-27B('
}
