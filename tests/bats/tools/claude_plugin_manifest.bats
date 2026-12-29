#!/usr/bin/env bats
# tests/bats/tools/claude_plugin_manifest.bats
# shell-common/lib/claude_plugin_manifest.sh — direct unit coverage for
# _claude_plugin_read_json_or (issue #1696, agy + codex PR #1697 review: the
# unified helper itself had no dedicated test, only indirect coverage through
# its four callers).

load '../test_helper'

setup() {
    setup_isolated_home
}

teardown() {
    teardown_isolated_home
}

FILE="${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/claude_plugin_manifest.sh"

@test "claude_plugin_manifest.sh sources cleanly under bash and defines the reader" {
    run bash --noprofile --norc -c "
        source '${FILE}'
        command -v _claude_plugin_read_json_or >/dev/null 2>&1 || { echo missing; exit 1; }
        echo defined
    "
    assert_success
    assert_output --partial 'defined'
}

@test "claude_plugin_manifest.sh sources cleanly under zsh and defines the reader" {
    run zsh --no-rcs -c "
        source '${FILE}'
        command -v _claude_plugin_read_json_or >/dev/null 2>&1 || { echo missing; exit 1; }
        echo defined
    "
    assert_success
    assert_output --partial 'defined'
}

@test "_claude_plugin_read_json_or returns the default when the file is missing" {
    run bash --noprofile --norc -c "
        source '${FILE}'
        _claude_plugin_read_json_or '$TEST_TEMP_HOME/does-not-exist.json' '{}'
    "
    assert_success
    assert_output '{}'
}

@test "_claude_plugin_read_json_or returns the default when the file is 0-byte" {
    : > "$TEST_TEMP_HOME/empty.json"
    run bash --noprofile --norc -c "
        source '${FILE}'
        _claude_plugin_read_json_or '$TEST_TEMP_HOME/empty.json' '{\"plugins\":[]}'
    "
    assert_success
    assert_output '{"plugins":[]}'
}

@test "_claude_plugin_read_json_or returns the default when the file is malformed JSON" {
    printf 'not json {' > "$TEST_TEMP_HOME/broken.json"
    run bash --noprofile --norc -c "
        source '${FILE}'
        _claude_plugin_read_json_or '$TEST_TEMP_HOME/broken.json' '{}'
    "
    assert_success
    assert_output '{}'
}

@test "_claude_plugin_read_json_or returns the file's compact JSON when valid" {
    cat > "$TEST_TEMP_HOME/manifest.json" <<'JSON'
{
  "kept": "org/kept"
}
JSON
    run bash --noprofile --norc -c "
        source '${FILE}'
        _claude_plugin_read_json_or '$TEST_TEMP_HOME/manifest.json' '{}'
    "
    assert_success
    assert_output '{"kept":"org/kept"}'
}

@test "_claude_plugin_known_marketplaces rewrites only https://github.com/<owner>/<repo>.git git sources (#2672)" {
    cat > "$BATS_TEST_TMPDIR/known.json" <<'JSON'
{
  "https":   {"source": {"source": "git", "url": "https://github.com/own/re.po.git"}, "installLocation": "/x"},
  "github":  {"source": {"source": "github", "repo": "a/b"}},
  "dir":     {"source": {"source": "directory", "path": "/opt/x"}},
  "ssh":     {"source": {"source": "git", "url": "git@github.com:own/repo.git"}},
  "ghes":    {"source": {"source": "git", "url": "https://ghes.example.com/own/repo.git"}},
  "suffix":  {"source": {"source": "git", "url": "https://github.com.evil.net/own/repo.git"}},
  "inpath":  {"source": {"source": "git", "url": "https://ghes.example.com/https://github.com/own/repo.git"}},
  "nourl":   {"source": {"source": "git"}},
  "caps":    {"source": {"source": "git", "url": "https://GitHub.com/Own/Repo.git"}}
}
JSON
    run bash -c ". '$FILE' 2>/dev/null; _claude_plugin_known_marketplaces '$BATS_TEST_TMPDIR/known.json'"
    assert_success
    [ "$output" = "$(jq -c '.https.source = {source: "github", repo: "own/re.po"}
        | .caps.source = {source: "github", repo: "Own/Repo"}' "$BATS_TEST_TMPDIR/known.json")" ]
}

@test "_claude_plugin_known_marketplaces fails on malformed JSON instead of reading it as empty (#2672)" {
    echo '{broken' > "$BATS_TEST_TMPDIR/known.json"
    run bash -c ". '$FILE' 2>/dev/null; _claude_plugin_known_marketplaces '$BATS_TEST_TMPDIR/known.json' 2>/dev/null"
    assert_failure
    assert_output ''
}

@test "the bootstrap copies of _claude_plugin_known_marketplaces match the shared one (#2672)" {
    local f want got
    _body() { sed -n '/^[[:space:]]*_claude_plugin_known_marketplaces() {$/,/^[[:space:]]*}$/p' "$1" | tr -d '[:space:]'; }
    want=$(_body "$FILE")
    [ -n "$want" ]
    for f in claude/hooks/plugin-sync.sh claude/plugin/reconcile.sh; do
        got=$(_body "${_BATS_REAL_DOTFILES_ROOT}/$f")
        [ "$got" = "$want" ] || { echo "drifted: $f" >&2; return 1; }
    done
}
