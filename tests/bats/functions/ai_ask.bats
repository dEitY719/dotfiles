#!/usr/bin/env bats
# tests/bats/functions/ai_ask.bats
# ai_ask (#2587): arbitrary-subject opinion fan-out over ai_fanout_run, plus
# --persist to one GHES issue. Every CLI (and gh) is a PATH stub; nothing
# reaches a real model or host.
load '../test_helper'

setup() {
    setup_isolated_home
    export NO_COLOR=1
    export TMPDIR="$TEST_TEMP_HOME/tmp"
    MOCK="$TEST_TEMP_HOME/bin"
    mkdir -p "$TMPDIR" "$MOCK"
    export PATH="$MOCK:$PATH"
    # Long opinion (> 80 bytes), echoing the inner cap it saw.
    for c in claude gw-long; do
        cat >"$MOCK/$c" <<'EOF'
#!/bin/sh
cat >/dev/null
echo "opinion from $(basename "$0") cap=${GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC-unset} args=$*"
echo "Claims: the design is sound. Risks: none that matter. I agree with the context overall."
EOF
    done
    # codex: exit 0 with a near-empty reply -> opinion gate.
    printf '#!/bin/sh\ncat >/dev/null\necho ok\n' >"$MOCK/codex"
    # gw-fail: a gateway wrapper that errors out.
    printf '#!/bin/sh\ncat >/dev/null\necho "gateway down" >&2\nexit 3\n' >"$MOCK/gw-fail"
    # agy: stubbed too, so the default-set test never reaches a real install.
    printf '#!/bin/sh\ncat >/dev/null\necho "agy stub down" >&2\nexit 2\n' >"$MOCK/agy"
    # Declared gateway wrappers (unlisted names are refused).
    export DOTFILES_AI_ASK_EXTRA_LANES=gw-long,gw-fail,nope-cli
    chmod +x "$MOCK"/*
    export DOTFILES_CLAUDE_CLI="$MOCK/claude"
    CTX="$TEST_TEMP_HOME/ctx.md"
    printf 'The context material.\n' >"$CTX"
    # shellcheck disable=SC1091
    DOTFILES_FORCE_INIT=1 source "$SHELL_COMMON/functions/ai_ask.sh"
}

teardown() {
    teardown_isolated_home
}

# ── usage errors ──────────────────────────────────────────────────────

@test "ai_ask: usage errors exit 2" {
    run ai_ask --context "$CTX"
    assert_failure 2
    assert_output --partial "--subject is required"
    run ai_ask --subject '..' --context "$CTX"
    assert_failure 2
    run ai_ask --subject s
    assert_failure 2
    assert_output --partial "--context is required"
    run ai_ask --subject s --context "$TEST_TEMP_HOME/missing"
    assert_failure 2
    assert_output --partial "context file not readable"
    run ai_ask --subject s --context - --question -
    assert_failure 2
    for t in 0 -1 abc 1.5 ''; do
        run ai_ask --subject s --context "$CTX" --timeout "$t"
        assert_failure 2
        assert_output --partial "--timeout must be a positive integer"
    done
    run ai_ask --subject s --context "$CTX" --bogus
    assert_failure 2
}

@test "ai_ask: --help prints usage and exits 0" {
    run ai_ask --help
    assert_success
    assert_output --partial "ai-ask --subject <name> --context"
}

# ── fan-out ───────────────────────────────────────────────────────────

@test "ai_ask: subject is sanitized into the run dir name" {
    run ai_ask --subject 'my design/doc v2!' --context "$CTX" --lanes claude
    assert_success
    assert_line "outputs: $TMPDIR/ai-ask/my-design-doc-v2-"
    [ -s "$TMPDIR/ai-ask/my-design-doc-v2-/claude.md" ]
}

@test "ai_ask: ok/skip lines in lane order, opinion gate, outputs line, exit 0 on partial failure" {
    run ai_ask --subject s1 --context "$CTX" --lanes claude,codex,gw-fail,gw-long,nope-cli
    assert_success
    [ "${#lines[@]}" -eq 6 ]
    assert_line --index 0 "claude:ok"
    assert_line --index 1 "$(printf 'codex:skip\treturned an empty opinion')"
    assert_line --index 2 "$(printf 'gw-fail:skip\tgateway down')"
    assert_line --index 3 "gw-long:ok"
    assert_line --index 4 "$(printf "nope-cli:skip\tRequired CLI 'nope-cli' not found in PATH")"
    assert_line --index 5 "outputs: $TMPDIR/ai-ask/s1"
    local d="$TMPDIR/ai-ask/s1"
    grep -q "opinion from claude" "$d/claude.md"
    # The gateway wrapper is dispatched read-only.
    grep -q -- '-p --disallowedTools Bash,Edit,Write,NotebookEdit,WebFetch,WebSearch' "$d/gw-long.md"
    # Gated / failed lanes leave no opinion file behind.
    [ ! -e "$d/codex.md" ]
    [ ! -e "$d/gw-fail.md" ]
    grep -q 'The context material.' "$d/prompt.md"
    grep -q 'Reply in the language of the question.' "$d/prompt.md"
}

@test "ai_ask: an undeclared PATH command is refused as a lane" {
    printf '#!/bin/sh\necho pwned >"$TMPDIR/ran"\n' >"$MOCK/rogue"
    chmod +x "$MOCK/rogue"
    run ai_ask --subject s7 --context "$CTX" --lanes claude,rogue
    assert_success
    assert_line --index 1 "$(printf "rogue:skip\tnot an ai-ask lane: 'rogue' (registered lanes or DOTFILES_AI_ASK_EXTRA_LANES)")"
    [ ! -e "$TMPDIR/ran" ]
}

@test "ai_ask: an invalid or repeated lane list fails before clearing the last run" {
    ai_ask --subject s8 --context "$CTX" --lanes claude >/dev/null
    run ai_ask --subject s8 --context "$CTX" --lanes claude,claude
    assert_failure 2
    run ai_ask --subject s8 --context "$CTX" --lanes 'claude,bad/lane'
    assert_failure 2
    [ -s "$TMPDIR/ai-ask/s8/claude.md" ]
}

@test "ai_ask: a long subject is capped under the file-name limit" {
    local s
    s=$(_ai_ask_subject "$(printf '설계%.0s' $(seq 1 80))")
    [ "${#s}" -lt 255 ]
}

@test "ai_ask: every lane skipping exits 1" {
    run ai_ask --subject s2 --context "$CTX" --lanes codex,gw-fail
    assert_failure 1
    assert_line --index 2 "outputs: $TMPDIR/ai-ask/s2"
}

@test "ai_ask: context from stdin and question file reach the prompt" {
    printf 'What about risk X?\n' >"$TEST_TEMP_HOME/q.md"
    run ai_ask --subject s3 --context - --question "$TEST_TEMP_HOME/q.md" --lanes claude <<<'stdin context'
    assert_success
    grep -q 'stdin context' "$TMPDIR/ai-ask/s3/prompt.md"
    grep -q 'What about risk X?' "$TMPDIR/ai-ask/s3/prompt.md"
}

@test "ai_ask: --timeout reaches the inner cap but does not leak into the caller" {
    unset GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC
    ai_ask --subject s4 --context "$CTX" --lanes gw-long --timeout 77 >/dev/null
    grep -q 'cap=77' "$TMPDIR/ai-ask/s4/gw-long.md"
    [ -z "${GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC+x}" ]
}

@test "ai_ask: a rerun of the same subject clears the previous opinions" {
    run ai_ask --subject s5 --context "$CTX" --lanes claude
    assert_success
    run ai_ask --subject s5 --context "$CTX" --lanes gw-long
    assert_success
    [ ! -e "$TMPDIR/ai-ask/s5/claude.md" ]
    [ -s "$TMPDIR/ai-ask/s5/gw-long.md" ]
}

@test "ai_ask: non-ASCII subjects of equal length get distinct run dirs" {
    [ "$(_ai_ask_subject '설계')" != "$(_ai_ask_subject '리뷰')" ]
}

@test "ai_ask: the run dir is a private git repo (codex refuses a non-repo cwd)" {
    ai_ask --subject s7 --context "$CTX" --lanes claude >/dev/null
    [ -d "$TMPDIR/ai-ask/s7/.git" ]
    [ "$(stat -c %a "$TMPDIR/ai-ask/s7")" = 700 ]
}

@test "ai_ask: a rerun may read the previous run's own context file" {
    ai_ask --subject s8 --context "$CTX" --lanes claude >/dev/null
    run ai_ask --subject s8 --context "$TMPDIR/ai-ask/s8/context.txt" --lanes claude
    assert_success
    grep -q 'The context material.' "$TMPDIR/ai-ask/s8/context.txt"
}

@test "ai_ask: a symlinked run dir is refused and its target left alone" {
    mkdir -p "$TEST_TEMP_HOME/victim" "$TMPDIR/ai-ask"
    echo keep >"$TEST_TEMP_HOME/victim/note.md"
    ln -s "$TEST_TEMP_HOME/victim" "$TMPDIR/ai-ask/s9"
    run ai_ask --subject s9 --context "$CTX" --lanes claude
    assert_failure 1
    assert_output --partial "unsafe run dir"
    [ -s "$TEST_TEMP_HOME/victim/note.md" ]
}

# ── default lanes per setup mode ──────────────────────────────────────

@test "ai_ask: default lanes — internal = registry + extra lanes" {
    export DOTFILES_SETUP_MODE=internal
    export DOTFILES_AI_ASK_EXTRA_LANES=' gw-a, gw-b '
    run _ai_ask_default_lanes
    assert_success
    assert_output "$(_ai_cli_names ,),gw-a,gw-b"
    unset DOTFILES_AI_ASK_EXTRA_LANES
    run _ai_ask_default_lanes
    assert_output "$(_ai_cli_names ,)"
}

@test "ai_ask: default lanes — external/public = generic set, extra lanes ignored" {
    export DOTFILES_AI_ASK_EXTRA_LANES='gw-a'
    for m in external public; do
        export DOTFILES_SETUP_MODE=$m
        run _ai_ask_default_lanes
        assert_output "claude,codex,agy"
    done
}

@test "ai_ask: no --lanes runs the mode default set" {
    export DOTFILES_SETUP_MODE=external
    run ai_ask --subject s6 --context "$CTX" --timeout 20
    assert_line --index 0 "claude:ok"
    assert_line --index 1 "$(printf 'codex:skip\treturned an empty opinion')"
    # The PATH stub answers, never a real agy install.
    assert_line --index 2 --regexp '^agy:skip.*(agy stub down|jq)'
}

# ── persist ───────────────────────────────────────────────────────────

_persist_setup() {
    export DOTFILES_GHES_HOST=ghes.example.invalid
    ai_ask --subject p1 --context "$CTX" --lanes claude,gw-long >/dev/null
    GH_LOG="$TEST_TEMP_HOME/gh.log"
    export GH_LOG
    cat >"$MOCK/gh" <<'EOF'
#!/bin/sh
printf 'GH_HOST=%s\n' "$GH_HOST" >>"$GH_LOG"
for a in "$@"; do printf 'arg=%s\n' "$a" >>"$GH_LOG"; done
while [ "$#" -gt 0 ]; do
    [ "$1" = --body-file ] && cp "$2" "$GH_LOG.body"
    shift
done
[ -n "${GH_FAIL-}" ] && { echo "HTTP 404: Not Found" >&2; exit 1; }
echo "https://ghes.example.invalid/your-org/your-repo/issues/7"
EOF
    chmod +x "$MOCK/gh"
}

@test "ai_ask --persist: no repo (flag or env) is a usage error" {
    _persist_setup
    unset DOTFILES_AI_ASK_PERSIST_REPO
    run ai_ask --persist --dir "$TMPDIR/ai-ask/p1" --subject p1
    assert_failure 2
    assert_output --partial "DOTFILES_AI_ASK_PERSIST_REPO"
    [ ! -e "$GH_LOG" ]
}

@test "ai_ask --persist: one GHES issue with summary + every opinion" {
    _persist_setup
    printf 'Synthesized summary.\n' >"$TEST_TEMP_HOME/sum.md"
    export DOTFILES_AI_ASK_PERSIST_REPO=your-org/env-repo
    run ai_ask --persist --dir "$TMPDIR/ai-ask/p1" --subject p1 --repo your-org/your-repo \
        --summary "$TEST_TEMP_HOME/sum.md"
    assert_success
    assert_output "persist:ok https://ghes.example.invalid/your-org/your-repo/issues/7"
    grep -qx 'GH_HOST=ghes.example.invalid' "$GH_LOG"
    grep -qx 'arg=your-org/your-repo' "$GH_LOG"
    grep -qx 'arg=ai-ask: p1' "$GH_LOG"
    grep -q 'Synthesized summary.' "$GH_LOG.body"
    grep -qx '## claude' "$GH_LOG.body"
    grep -qx '## gw-long' "$GH_LOG.body"
    run grep -qx '## prompt' "$GH_LOG.body"
    assert_failure
}

@test "ai_ask --persist: repo from env, gh failure soft-fails with exit 1" {
    _persist_setup
    export DOTFILES_AI_ASK_PERSIST_REPO=your-org/env-repo GH_FAIL=1
    run ai_ask --persist --dir "$TMPDIR/ai-ask/p1" --subject p1
    assert_failure 1
    assert_output "$(printf 'persist:skip\tHTTP 404: Not Found')"
    grep -qx 'arg=your-org/env-repo' "$GH_LOG"
}

@test "ai_ask --persist: missing dir or no opinions -> persist:skip" {
    _persist_setup
    run ai_ask --persist --dir "$TEST_TEMP_HOME/nope" --subject p1 --repo o/r
    assert_failure 1
    assert_output --partial "persist:skip"
    mkdir -p "$TEST_TEMP_HOME/empty"
    : >"$TEST_TEMP_HOME/empty/prompt.md"
    run ai_ask --persist --dir "$TEST_TEMP_HOME/empty" --subject p1 --repo o/r
    assert_failure 1
    assert_output --partial "not an ai-ask run dir"
    : >"$TEST_TEMP_HOME/empty/context.txt"
    run ai_ask --persist --dir "$TEST_TEMP_HOME/empty" --subject p1 --repo o/r
    assert_failure 1
    assert_output --partial "no opinions"
    [ ! -e "$GH_LOG" ]
}

@test "ai_ask --persist: a repo that could leave the GHES host is rejected" {
    _persist_setup
    for r in github.com/o/r https://github.com/o/r git@github.com:o/r repo-only; do
        run ai_ask --persist --dir "$TMPDIR/ai-ask/p1" --subject p1 --repo "$r"
        assert_failure 2
    done
    [ ! -e "$GH_LOG" ]
}

@test "ai_ask --persist: a summary inside the run dir is not listed as an opinion" {
    _persist_setup
    printf 'Sum.\n' >"$TMPDIR/ai-ask/p1/summary.md"
    run ai_ask --persist --dir "$TMPDIR/ai-ask/p1" --subject p1 --repo o/r \
        --summary "$TMPDIR/ai-ask/p1/summary.md"
    assert_success
    run grep -qx '## summary' "$GH_LOG.body"
    assert_failure
}
