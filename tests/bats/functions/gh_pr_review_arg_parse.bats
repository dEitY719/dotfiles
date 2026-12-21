#!/usr/bin/env bats
# tests/bats/functions/gh_pr_review_arg_parse.bats
# Verify the Step 1 arg-parsing + Step 3 preset-normalization logic
# documented in the gh-pr-review skill (gh-pr-skills repo since #1680),
# now shipped as shell-common/functions/gh_pr_review.sh.
# Source-of-truth fixture: _fixtures/gh_pr_review_arg_parse.sh.
#
# Covers issue #637's Acceptance Criteria:
#   - --ai required, single value, allowed enum
#   - --review default, allowed enum, KR alias normalization, exit 2 on unknown
#   - --user is claude-only (cross-AI rejection)
#   - --no-post-comment flag
#   - help passthrough (-h / --help / help)

load '../test_helper'

setup() {
    setup_isolated_home
    # shellcheck disable=SC1091
    source "${_BATS_REAL_DOTFILES_ROOT}/tests/bats/functions/_fixtures/gh_pr_review_arg_parse.sh"
}

teardown() {
    teardown_isolated_home
}

# ---- --ai gate -------------------------------------------------------------

@test "ai: missing --ai → exit 2 + 'missing required flag'" {
    run gh_pr_review_parse 99
    assert_failure 2
    assert_output --partial "missing required flag: --ai"
}

@test "ai: unknown --ai value → exit 2 + allowed list" {
    run gh_pr_review_parse --ai chatgpt 99
    assert_failure 2
    assert_output --partial "Unknown --ai value: 'chatgpt'"
    assert_output --partial "allowed: codex, agy, claude, claude-onprem, opencode, opencode-onprem, hermes, omp"
}

@test "ai: --ai codex → ok, ai=codex" {
    run gh_pr_review_parse --ai codex 99
    assert_success
    assert_output --partial "ai=codex"
    assert_output --partial "pr=99"
}

@test "ai: --ai=agy (= form) → ok, ai=agy" {
    run gh_pr_review_parse --ai=agy 99
    assert_success
    assert_output --partial "ai=agy"
}

@test "ai: --ai gemini → exit 2 (removed value)" {
    run gh_pr_review_parse --ai gemini 99
    assert_failure 2
    assert_output --partial "Unknown --ai value: 'gemini'"
}

@test "ai: --ai claude → ok, ai=claude" {
    run gh_pr_review_parse --ai claude 99
    assert_success
    assert_output --partial "ai=claude"
}

@test "ai: --ai opencode → ok, ai=opencode" {
    run gh_pr_review_parse --ai opencode 99
    assert_success
    assert_output --partial "ai=opencode"
    assert_output --partial "pr=99"
}

@test "ai: --ai hermes → ok, ai=hermes" {
    run gh_pr_review_parse --ai hermes 99
    assert_success
    assert_output --partial "ai=hermes"
    assert_output --partial "pr=99"
}

@test "ai: --ai at end of argv (no value) → exit 2 + 'missing value'" {
    run gh_pr_review_parse --ai
    assert_failure 2
    assert_output --partial "missing value for --ai"
}

@test "review: --review at end of argv (no value) → exit 2" {
    run gh_pr_review_parse --ai codex --review
    assert_failure 2
    assert_output --partial "missing value for --review"
}

@test "user: --user at end of argv (no value) → exit 2" {
    run gh_pr_review_parse --ai claude --user
    assert_failure 2
    assert_output --partial "missing value for --user"
}

# ---- --review enum + KR alias ---------------------------------------------

@test "review: default when omitted" {
    run gh_pr_review_parse --ai codex 99
    assert_success
    assert_output --partial "review=default"
}

@test "review: explicit --review thorough → ok" {
    run gh_pr_review_parse --ai codex --review thorough 99
    assert_success
    assert_output --partial "review=thorough"
}

@test "review: KR alias 보통 → default" {
    run gh_pr_review_parse --ai codex --review 보통 99
    assert_success
    assert_output --partial "review=default"
}

@test "review: KR alias 간단 → quick" {
    run gh_pr_review_parse --ai codex --review 간단 99
    assert_success
    assert_output --partial "review=quick"
}

@test "review: KR alias 꼼꼼 → thorough" {
    run gh_pr_review_parse --ai codex --review 꼼꼼 99
    assert_success
    assert_output --partial "review=thorough"
}

@test "review: KR alias 꼼꼼하게 → thorough" {
    run gh_pr_review_parse --ai claude --review 꼼꼼하게 99
    assert_success
    assert_output --partial "review=thorough"
}

@test "review: KR alias 보안 → security" {
    run gh_pr_review_parse --ai agy --review 보안 99
    assert_success
    assert_output --partial "review=security"
}

@test "review: KR alias 성능 → performance" {
    run gh_pr_review_parse --ai agy --review 성능 99
    assert_success
    assert_output --partial "review=performance"
}

@test "review: unknown --review value → exit 2 + allowed enum" {
    run gh_pr_review_parse --ai codex --review unknown 99
    assert_failure 2
    assert_output --partial "Unknown --review value: 'unknown'"
    assert_output --partial "Allowed: default | quick | thorough | security | performance"
    assert_output --partial "Korean aliases"
}

@test "review: free-text rejected even when it 'sounds' valid" {
    # The skill explicitly rejects free text — only the 5 enum +
    # 5 KR aliases above pass.
    run gh_pr_review_parse --ai claude --review "꼼꼼하게 봐줘" 99
    assert_failure 2
    assert_output --partial "Unknown --review value"
}

# ---- --user gate (claude-only) --------------------------------------------

@test "user: --user with --ai codex → exit 2 (cross-AI rejected)" {
    run gh_pr_review_parse --ai codex --user work 99
    assert_failure 2
    assert_output --partial "--user is only valid with --ai claude"
}

@test "user: --user with --ai agy → exit 2 (cross-AI rejected)" {
    run gh_pr_review_parse --ai agy --user work 99
    assert_failure 2
    assert_output --partial "--user is only valid with --ai claude"
}

@test "user: --user with --ai opencode → exit 2 (cross-AI rejected)" {
    run gh_pr_review_parse --ai opencode --user work 99
    assert_failure 2
    assert_output --partial "--user is only valid with --ai claude"
}

@test "user: --user with --ai hermes → exit 2 (cross-AI rejected)" {
    run gh_pr_review_parse --ai hermes --user work 99
    assert_failure 2
    assert_output --partial "--user is only valid with --ai claude"
}

@test "user: --user work with --ai claude → ok, user=work" {
    run gh_pr_review_parse --ai claude --user work 99
    assert_success
    assert_output --partial "user=work"
}

@test "user: --user omitted → empty (preserve current shell CLAUDE_CONFIG_DIR)" {
    run gh_pr_review_parse --ai claude 99
    assert_success
    assert_output --partial "user="
    refute_output --partial "user=personal"
}

# ---- --no-post-comment + positional args ---------------------------------

@test "post-comment: default ON (post_comment=1)" {
    run gh_pr_review_parse --ai codex 99
    assert_success
    assert_output --partial "post_comment=1"
}

@test "post-comment: --no-post-comment flag → post_comment=0" {
    run gh_pr_review_parse --ai codex --no-post-comment 99
    assert_success
    assert_output --partial "post_comment=0"
}

@test "positional: pr-number + remote → pr=99, remote=upstream" {
    run gh_pr_review_parse --ai codex 99 upstream
    assert_success
    assert_output --partial "pr=99"
    assert_output --partial "remote=upstream"
}

@test "positional: remote defaults to origin" {
    run gh_pr_review_parse --ai codex 99
    assert_success
    assert_output --partial "remote=origin"
}

# ---- help passthrough -----------------------------------------------------

@test "help: -h short flag → help_requested=1, no parse" {
    run gh_pr_review_parse -h
    assert_success
    assert_output "help_requested=1"
}

@test "help: --help long flag → help_requested=1" {
    run gh_pr_review_parse --help
    assert_success
    assert_output "help_requested=1"
}

@test "help: 'help' literal → help_requested=1" {
    run gh_pr_review_parse help
    assert_success
    assert_output "help_requested=1"
}
