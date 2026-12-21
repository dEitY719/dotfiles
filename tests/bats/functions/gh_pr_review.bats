#!/usr/bin/env bats
# tests/bats/functions/gh_pr_review.bats
# Coverage for the production shell function `gh_pr_review` introduced
# in issue #664. Exercises the deterministic surface (loading, help,
# require_ai_cli, prompt builder, comment body builder, post-comment
# guards) without invoking real AI CLIs or the live GitHub API.
#
# The Step 1 arg-parser is already covered by
# tests/bats/functions/gh_pr_review_arg_parse.bats (the fixture now
# sources this same production file); this suite does NOT duplicate
# those cases — it covers what the fixture cannot.

load '../test_helper'

setup() {
    setup_isolated_home
    # Fake model so lanes reaching the opencode stub run; the #2007 tests
    # unset it to cover the fallback and the unconfigured skip.
    export DOTFILES_OPENCODE_REVIEW_MODEL="example-corp/example-model"
}

teardown() {
    # Sweep this file's own /tmp naming convention even when a test's
    # assertions abort mid-body before its own `rm -f` runs (agy review,
    # PR #1282 / issue #1276) — teardown_isolated_home only cleans
    # $TEST_TEMP_HOME, not real /tmp.
    # Only the mktemp-random names (a non-digit in the suffix), and only
    # stale ones. The fallback form `...<pr>.<PID>` is PID-derived and
    # belongs to whichever run is alive, and a young random name may be a
    # concurrent run's in-flight prompt file — sweeping either from here
    # failed that run's SIGINT precondition / PROMPT_FILE read (#2047).
    # Litter from an aborted assertion is swept by a later run once stale.
    find /tmp -maxdepth 1 -name 'gh-pr-review-prompt.*' -mmin +10 \
        ! -regex '.*\.[0-9]*' -delete 2>/dev/null
    # Same reason for the #1283 fallback-path tests, scoped to this
    # process's own PID so a concurrent run is never touched.
    rm -f "/tmp/gh-pr-review-out.$$" "/tmp/gh-pr-review-body.$$"
    # Same for the #1286 stderr-allocator tests, one path per AI lane.
    rm -f "/tmp/gh-pr-review-stderr.codex.$$" \
        "/tmp/gh-pr-review-stderr.agy.$$" \
        "/tmp/gh-pr-review-stderr.claude.$$" \
        "/tmp/gh-pr-review-stderr.opencode.$$"
    # The #1286 interrupt harness runs gh_pr_review in its own process
    # group, so its fallback paths carry the harness PID, not ours. Kill
    # any survivor of an aborted assertion and sweep its litter.
    if [ -n "${_HARNESS_PID-}" ]; then
        kill -9 "-$_HARNESS_PID" 2>/dev/null || true
        rm -f "$_HARNESS_PROMPT_FB" \
            "/tmp/gh-pr-review-out.$_HARNESS_PID" \
            "/tmp/gh-pr-review-body.$_HARNESS_PID" \
            "/tmp/gh-pr-review-stderr.codex.$_HARNESS_PID"
    fi
    teardown_isolated_home
}

# Source the production module directly into the bats shell. The
# interactive guard would normally short-circuit, but DOTFILES_FORCE_INIT
# (set by test_helper) bypasses it. This is the same pattern the
# fixture uses, so loading semantics stay aligned.
_source_module() {
    # shellcheck disable=SC1091
    source "${_BATS_REAL_DOTFILES_ROOT}/shell-common/functions/gh_pr_review.sh"
}

# ---------------------------------------------------------------------------
# Loading
# ---------------------------------------------------------------------------

@test "bash: gh_pr_review function exists after sourcing" {
    run_in_bash 'declare -f gh_pr_review >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: gh-pr-review alias resolves to gh_pr_review" {
    run_in_bash "alias gh-pr-review 2>/dev/null | grep -q gh_pr_review && echo ok"
    assert_success
    assert_output --partial "ok"
}

@test "zsh: gh_pr_review function exists after sourcing" {
    run_in_zsh 'typeset -f gh_pr_review >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

# Issue #1454: the guard read ${BASH_SOURCE[0]}, which zsh never populates,
# so under zsh it self-disabled on the very first line and every prior test
# here only ever proved the bash path. Prove the guard really fires when a
# zsh shell sources this file, with a $HOME whose dotfiles is an unrelated
# repo. The file is re-sourced explicitly rather than read off zsh/main.zsh's
# functions block because both loaders source with `2>/dev/null` (safe_source /
# load_category), which would swallow the very stderr under test.
@test "zsh: #1454 foreign-checkout guard warns when sourced under zsh" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not available"
    command -v git >/dev/null 2>&1 || skip "git not available"

    local foreign_home="$TEST_TEMP_HOME/foreign-home"
    mkdir -p "$foreign_home/dotfiles"
    git -C "$foreign_home/dotfiles" init -q -b main
    git -C "$foreign_home/dotfiles" -c user.email=t@t -c user.name=t \
        commit --allow-empty -q -m init

    export HOME="$foreign_home"
    run_in_zsh '. "$SHELL_COMMON/functions/gh_pr_review.sh"'
    assert_success
    assert_output --partial "[WARN] dotfiles: loaded from a foreign checkout"
    assert_output --partial "shell-common/functions/gh_pr_review.sh"
}

# ---------------------------------------------------------------------------
# Help surface (bypasses all preconditions)
# ---------------------------------------------------------------------------

@test "bash: no args prints help" {
    run_in_bash 'gh_pr_review'
    assert_success
    assert_output --partial "gh-pr-review"
    assert_output --partial "--ai"
}

@test "bash: --help prints help with usage block" {
    run_in_bash 'gh_pr_review --help'
    assert_success
    assert_output --partial "Usage:"
    assert_output --partial "gh-pr-review --ai"
}

@test "bash: -h prints help" {
    run_in_bash 'gh_pr_review -h'
    assert_success
    assert_output --partial "Usage:"
}

@test "bash: help documents all five review presets" {
    # The closed enum is part of the user contract. If any preset is
    # ever silently dropped, /gh-pr-review --review <preset> still
    # 'works' but the helper can no longer route correctly. Catch the
    # drift at help generation time.
    run_in_bash 'gh_pr_review --help'
    assert_success
    assert_output --partial "default"
    assert_output --partial "quick"
    assert_output --partial "thorough"
    assert_output --partial "security"
    assert_output --partial "performance"
}

@test "gh_pr_review: parser errors preserve exit 2" {
    _source_module

    run _gh_pr_review_main --ai chatgpt 99
    assert_failure 2
    assert_output --partial "Unknown --ai value: 'chatgpt'"
}

# ---------------------------------------------------------------------------
# _gh_pr_review_require_auth — host-scoped `gh auth status` gate (#1905)
# ---------------------------------------------------------------------------

# Stub `gh` whose `auth status` fails unless pinned to github.com via
# --hostname, mimicking a hosts.yml that carries a dead second host.
_stub_gh_dead_other_host() {
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/gh" <<'EOF'
#!/bin/sh
if [ "$1 $2" = "auth status" ]; then
    [ "$3" = "--hostname" ] && [ "$4" = "github.com" ] && exit 0
    exit 1
fi
exit 0
EOF
    chmod +x "$stub_dir/gh"
    export PATH="$stub_dir:$PATH"
}

_fake_repo_with_origin() {
    cd "$TEST_TEMP_HOME" && git init -q repo && cd repo &&
        git remote add origin "$1"
}

@test "require_auth: dead unrelated host does not fail the gate (#1905)" {
    _source_module
    _stub_gh_dead_other_host
    _fake_repo_with_origin git@github.com:owner/repo.git
    run _gh_pr_review_require_auth origin
    assert_success
}

@test "require_auth: unauthenticated target host still fails, naming the host (#1905)" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    printf '#!/bin/sh\nexit 1\n' >"$stub_dir/gh"
    chmod +x "$stub_dir/gh"
    _fake_repo_with_origin git@github.com:owner/repo.git
    PATH="$stub_dir:$PATH" run _gh_pr_review_require_auth origin
    assert_failure 1
    assert_output --partial "gh CLI not authenticated for github.com"
}

# ---------------------------------------------------------------------------
# GH_HOST pin from <remote>'s URL host with an explicit PR number (#2313)
# ---------------------------------------------------------------------------

# Stub `gh`: `auth status` passes; `pr view` records the GH_HOST it received,
# then fails like a PR looked up on the wrong server.
_stub_gh_record_host() {
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/gh" <<EOF
#!/bin/sh
if [ "\$1 \$2" = "pr view" ]; then
    printf '%s\n' "\${GH_HOST-<unset>}" >"$TEST_TEMP_HOME/gh_host.log"
    printf '\nGraphQL: Could not resolve to a PullRequest (repository.pullRequest)\nsecond line\n' >&2
    exit 1
fi
exit 0
EOF
    chmod +x "$stub_dir/gh"
    export PATH="$stub_dir:$PATH"
    export DOTFILES_GHES_HOST="ghes.example.com"
    _ai_cli_require() { return 0; }
}

@test "pin_host: GHES remote + unset GH_HOST + explicit PR → fetch goes to GHES (#2313)" {
    _source_module
    _stub_gh_record_host
    _fake_repo_with_origin git@ghes.example.com:owner/repo.git
    unset GH_HOST
    run _gh_pr_review_main --ai codex 7 origin
    assert_failure 1
    run cat "$TEST_TEMP_HOME/gh_host.log"
    assert_output "ghes.example.com"
}

@test "pin_host: a preset GH_HOST is not overwritten (#2313)" {
    _source_module
    _stub_gh_record_host
    _fake_repo_with_origin git@ghes.example.com:owner/repo.git
    GH_HOST=preset.example.com run _gh_pr_review_main --ai codex 7 origin
    assert_failure 1
    run cat "$TEST_TEMP_HOME/gh_host.log"
    assert_output "preset.example.com"
}

@test "pin_host: github.com remote keeps github.com (#2313)" {
    _source_module
    _stub_gh_record_host
    _fake_repo_with_origin git@github.com:owner/repo.git
    unset GH_HOST
    run _gh_pr_review_main --ai codex 7 origin
    assert_failure 1
    run cat "$TEST_TEMP_HOME/gh_host.log"
    assert_output "github.com"
}

@test "pin_host: the pin does not leak into a caller that sourced the file (#2313)" {
    _source_module
    _stub_gh_record_host
    _fake_repo_with_origin git@ghes.example.com:owner/repo.git
    unset GH_HOST
    _gh_pr_review_main --ai codex 7 origin 2>/dev/null || true
    [ "$(cat "$TEST_TEMP_HOME/gh_host.log")" = "ghes.example.com" ]
    [ -z "${GH_HOST+set}" ]
}

@test "zsh: the pin does not leak into a caller that sourced the file (#2313)" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not available"
    _stub_gh_record_host
    _fake_repo_with_origin git@ghes.example.com:owner/repo.git
    unset GH_HOST
    run_in_zsh '_ai_cli_require() { return 0; }
        _gh_pr_review_main --ai codex 7 origin 2>/dev/null
        printf "after=%s\n" "${GH_HOST-<unset>}"'
    assert_output --partial "after=<unset>"
    run cat "$TEST_TEMP_HOME/gh_host.log"
    assert_output "ghes.example.com"
}

@test "pin_host: an unresolvable remote leaves GH_HOST unset (#2313)" {
    _source_module
    _fake_repo_with_origin git@github.com:owner/repo.git
    unset GH_HOST
    _gh_pr_review_pin_host no-such-remote
    [ -z "${GH_HOST+set}" ]
}

@test "fetch_meta: failure message carries gh's first non-empty stderr line (#2313)" {
    _source_module
    _stub_gh_record_host
    _fake_repo_with_origin git@github.com:owner/repo.git
    run _gh_pr_review_main --ai codex 7 origin
    assert_failure 1
    assert_output --partial "PR #7 could not be fetched from owner/repo: GraphQL: Could not resolve to a PullRequest"
    refute_output --partial "second line"
}

# ---------------------------------------------------------------------------
# _ai_cli_require — PATH pre-flight
# ---------------------------------------------------------------------------

@test "require_ai_cli: unknown value → exit 2" {
    _source_module
    run _ai_cli_require chatgpt
    assert_failure 2
    assert_output --partial "Unknown --ai value: 'chatgpt'"
}

@test "require_ai_cli: missing CLI → exit 1 with canonical message" {
    # Force an empty PATH so no AI CLI can possibly be found. The bash
    # builtins still resolve because `command -v` is a shell builtin.
    _source_module
    PATH="" run _ai_cli_require codex
    assert_failure 1
    assert_output --partial "Required CLI 'codex' not found in PATH"
}

@test "require_ai_cli: present CLI → exit 0" {
    # Stage a stub `codex` binary in a sandbox PATH so we can verify the
    # success branch without depending on whatever the host has installed.
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/codex" <<'EOF'
#!/bin/sh
exit 0
EOF
    chmod +x "$stub_dir/codex"
    PATH="$stub_dir:$PATH" run _ai_cli_require codex
    assert_success
}

@test "require_ai_cli: agy without jq → exit 1 naming jq, not agy (#1761 transport dep)" {
    # PR #1765 codex BLOCKER: the stream-json lane needs jq as much as it
    # needs agy, but preflight only knew about the CLI.
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    printf '#!/bin/sh\nexit 0\n' >"$stub_dir/agy"
    chmod +x "$stub_dir/agy"
    # agy present, jq absent — the PATH holds the stub and nothing else.
    PATH="$stub_dir" run _ai_cli_require agy
    assert_failure 1
    assert_output --partial "Required CLI 'jq' not found in PATH"
    refute_output --partial "Required CLI 'agy'"
}

# #2069 removed the internal-PC gate: the setup mode no longer refuses
# opencode / hermes, so these tests need no `_dotfiles_setup_mode` stub (#2074);
# only the real prerequisites (the CLI on PATH) still do. The `internal-PC`
# refutes guard against the gate message coming back.
@test "require_ai_cli: opencode is not setup-mode gated (#2069)" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    printf '#!/bin/sh\nexit 0\n' >"$stub_dir/opencode"
    chmod +x "$stub_dir/opencode"

    PATH="$stub_dir" run _ai_cli_require opencode
    assert_success
    refute_output --partial "internal-PC"
}

@test "require_ai_cli: opencode still requires the CLI" {
    _source_module

    PATH="" run _ai_cli_require opencode
    assert_failure 1
    assert_output --partial "Required CLI 'opencode' not found in PATH"
    refute_output --partial "internal-PC"
}

@test "gh_pr_review: opencode preflight reaches the PATH check (#2069)" {
    _source_module
    _stub_gh_noop

    # gh stub + coreutils only, so the AI CLI itself is what is missing.
    PATH="$TEST_TEMP_HOME/bin:/usr/bin:/bin" run _gh_pr_review_main --ai opencode 1337 origin
    assert_failure 1
    assert_output --partial "Required CLI 'opencode' not found in PATH"
    refute_output --partial "internal-PC"
}

@test "require_ai_cli: hermes is not setup-mode gated (#2069)" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    printf '#!/bin/sh\nexit 0\n' >"$stub_dir/hermes"
    chmod +x "$stub_dir/hermes"

    PATH="$stub_dir" run _ai_cli_require hermes
    assert_success
    refute_output --partial "internal-PC"
}

@test "require_ai_cli: hermes still requires the CLI" {
    _source_module

    PATH="" run _ai_cli_require hermes
    assert_failure 1
    assert_output --partial "Required CLI 'hermes' not found in PATH"
    refute_output --partial "internal-PC"
}

@test "gh_pr_review: hermes preflight reaches the PATH check (#2069)" {
    _source_module
    _stub_gh_noop

    # gh stub + coreutils only, so the AI CLI itself is what is missing.
    PATH="$TEST_TEMP_HOME/bin:/usr/bin:/bin" run _gh_pr_review_main --ai hermes 1337 origin
    assert_failure 1
    assert_output --partial "Required CLI 'hermes' not found in PATH"
    refute_output --partial "internal-PC"
}

# ---------------------------------------------------------------------------
# Prompt builder — preset selection + diff section
# ---------------------------------------------------------------------------

# Stub `gh` so `_gh_pr_review_build_prompt` can exercise its diff-fetch
# branch without reaching the live GitHub API. The builder tolerates a
# non-zero `gh pr diff` exit (`|| true`), so the stub is allowed to be
# a no-op; the framing markers must still land in the output file.
_stub_gh_noop() {
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/gh" <<'EOF'
#!/bin/sh
exit 0
EOF
    chmod +x "$stub_dir/gh"
    export PATH="$stub_dir:$PATH"
}

@test "build_prompt: default preset writes 7-dimension body + diff markers" {
    _source_module
    _stub_gh_noop
    local out="$TEST_TEMP_HOME/prompt-default.txt"
    _gh_pr_review_build_prompt default "$out" 99 owner/repo main feature
    [ -f "$out" ]
    run grep -q "second-opinion reviewer" "$out"
    assert_success
    run grep -q "7 dimensions" "$out"
    assert_success
    run grep -q "PR DIFF (PR #99, repo owner/repo" "$out"
    assert_success
    run grep -q "END PR DIFF" "$out"
    assert_success
}

@test "build_prompt: quick preset routes to BLOCKER-only body" {
    _source_module
    _stub_gh_noop
    local out="$TEST_TEMP_HOME/prompt-quick.txt"
    _gh_pr_review_build_prompt quick "$out" 1 a/b base head
    run grep -q "ONLY surface BLOCKER findings" "$out"
    assert_success
}

@test "build_prompt: security preset routes to security-lens body" {
    _source_module
    _stub_gh_noop
    local out="$TEST_TEMP_HOME/prompt-sec.txt"
    _gh_pr_review_build_prompt security "$out" 2 a/b base head
    run grep -q "Security-focused review" "$out"
    assert_success
}

@test "build_prompt: unknown preset returns exit 2" {
    _source_module
    _stub_gh_noop
    local out="$TEST_TEMP_HOME/prompt-bad.txt"
    run _gh_pr_review_build_prompt unknown "$out" 1 a/b base head
    assert_failure 2
}

# ---------------------------------------------------------------------------
# Prompt-file path allocator — parallel-lane collision guard (issue #1276)
# ---------------------------------------------------------------------------

@test "mktemp_prompt: different ai, same PR → two distinct lane-tagged paths" {
    _source_module
    local agy_path codex_path
    agy_path=$(_ai_cli_mktemp_prompt agy 99)
    codex_path=$(_ai_cli_mktemp_prompt codex 99)
    [ -n "$agy_path" ]
    [ -n "$codex_path" ]
    [ "$agy_path" != "$codex_path" ]
    case "$agy_path" in *agy*) ;; *) false ;; esac
    case "$codex_path" in *codex*) ;; *) false ;; esac
    rm -f "$agy_path" "$codex_path"
}

@test "mktemp_prompt: PR token with path-traversal chars is sanitized, never escapes /tmp" {
    _source_module
    local p
    p=$(_ai_cli_mktemp_prompt codex "../../etc/passwd")
    [ -n "$p" ]
    case "$p" in /tmp/gh-pr-review-prompt.codex.*) ;; *) false ;; esac
    case "$p" in *..* | */etc/*) false ;; esac
    rm -f "$p"
}

@test "mktemp_prompt: same ai + PR twice → still distinct (retries never collide)" {
    _source_module
    local first second
    first=$(_ai_cli_mktemp_prompt codex 99)
    second=$(_ai_cli_mktemp_prompt codex 99)
    [ "$first" != "$second" ]
    rm -f "$first" "$second"
}

@test "mktemp_prompt: returned path exists as a file" {
    _source_module
    local p
    p=$(_ai_cli_mktemp_prompt claude 1276)
    [ -f "$p" ]
    case "$p" in /tmp/gh-pr-review-prompt.claude.1276.*) ;; *) false ;; esac
    rm -f "$p"
}

# ---------------------------------------------------------------------------
# Temp-path allocator — predictable-PID symlink hardening (issue #1283)
# ---------------------------------------------------------------------------

# Stage a `mktemp` that always fails, so the allocator is forced onto its
# $$-suffixed fallback branch — the branch a local attacker can predict.
# Only setup/teardown of this suite use the real mktemp, and both run
# outside the test body, so shadowing it here is safe.
_stub_mktemp_failing() {
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/mktemp" <<'EOF'
#!/bin/sh
echo "simulated mktemp failure" >&2
exit 1
EOF
    chmod +x "$stub_dir/mktemp"
    export PATH="$stub_dir:$PATH"
    hash -r 2>/dev/null || true
}

# Single source of truth for the codex/1283 fallback path these tests share,
# so the naming template only needs to change in one place. `$$` is the bats
# test process PID and is inherited unchanged by the subshell `run` uses, so
# this is exactly the path the allocator tries.
_prompt_fallback_path() {
    printf '/tmp/gh-pr-review-prompt.codex.1283.%s\n' "$$"
}

@test "mktemp_safe: mktemp fails + symlink pre-planted at fallback path → refuses, victim untouched" {
    _source_module
    _stub_mktemp_failing
    local victim="$TEST_TEMP_HOME/victim.txt"
    printf 'original\n' >"$victim"
    local fallback
    fallback=$(_prompt_fallback_path)
    rm -f "$fallback"
    ln -s "$victim" "$fallback"

    run _ai_cli_mktemp_prompt codex 1283
    assert_failure
    refute_output --partial "/tmp/gh-pr-review-prompt"

    # The redirect must not have followed the link.
    [ -L "$fallback" ]
    run cat "$victim"
    assert_output "original"
    rm -f "$fallback"
}

@test "mktemp_safe: mktemp fails + regular file pre-planted at fallback path → refuses, file untouched" {
    _source_module
    _stub_mktemp_failing
    local fallback
    fallback=$(_prompt_fallback_path)
    printf 'squatted\n' >"$fallback"

    run _ai_cli_mktemp_prompt codex 1283
    assert_failure
    refute_output --partial "/tmp/gh-pr-review-prompt"

    run cat "$fallback"
    assert_output "squatted"
    rm -f "$fallback"
}

@test "mktemp_safe: mktemp fails with a clear fallback path → exclusive create succeeds" {
    _source_module
    _stub_mktemp_failing
    local fallback
    fallback=$(_prompt_fallback_path)
    rm -f "$fallback"

    run _ai_cli_mktemp_prompt codex 1283
    assert_success
    assert_output "$fallback"
    [ -f "$fallback" ]
    [ ! -L "$fallback" ]
    rm -f "$fallback"
}

@test "mktemp_safe: out/body templates fall back to their own \$\$ paths, not a shared one" {
    _source_module
    _stub_mktemp_failing
    local out body
    rm -f "/tmp/gh-pr-review-out.$$" "/tmp/gh-pr-review-body.$$"
    out=$(_ai_cli_mktemp_safe "/tmp/gh-pr-review-out.XXXXXX")
    body=$(_ai_cli_mktemp_safe "/tmp/gh-pr-review-body.XXXXXX")
    [ "$out" = "/tmp/gh-pr-review-out.$$" ]
    [ "$body" = "/tmp/gh-pr-review-body.$$" ]
    [ -f "$out" ]
    [ -f "$body" ]
    rm -f "$out" "$body"
}

@test "mktemp_safe: fallback file is mode 0600 even under a permissive umask" {
    # `mktemp` guarantees 0600; the noclobber fallback creates the file with
    # a plain redirect, which honours the ambient umask instead. Under the
    # very common `022` that would leave the prompt / AI output / comment
    # body world-readable to other local users (codex review, PR #1284).
    _source_module
    _stub_mktemp_failing
    local fallback="/tmp/gh-pr-review-out.$$"
    rm -f "$fallback"

    local _prev_umask
    _prev_umask=$(umask)
    umask 022
    run _ai_cli_mktemp_safe "/tmp/gh-pr-review-out.XXXXXX"
    umask "$_prev_umask"

    assert_success
    assert_output "$fallback"
    run stat -c '%a' "$fallback"
    assert_success
    assert_output "600"
    rm -f "$fallback"
}

@test "mktemp_safe: two same-\$\$ racers on one fallback path → exactly one wins, loser fails closed" {
    # Issue #1286 item 3 — `$$` is the *parent* shell's PID and does not
    # change in a subshell, so two `&`-forked writers inside one script
    # derive the identical fallback path and genuinely race for it. This
    # reconfirms the documented contract: `set -C` opens with
    # O_CREAT|O_EXCL, which the kernel serializes, so the loser fails
    # closed (no output, non-zero exit) instead of clobbering the winner.
    # A passing run is the reason the fallback naming stays `$$`-derived
    # rather than mixing in `$RANDOM`.
    _source_module
    _stub_mktemp_failing
    local fallback="/tmp/gh-pr-review-out.$$"
    rm -f "$fallback"
    local race_dir="$TEST_TEMP_HOME/race"
    mkdir -p "$race_dir"

    local i racers=()
    for i in 1 2; do
        (
            if p=$(_ai_cli_mktemp_safe "/tmp/gh-pr-review-out.XXXXXX"); then
                printf 'racer-%s\n' "$i" >>"$p"
                printf '%s' "$p" >"$race_dir/$i.path"
                echo 0 >"$race_dir/$i.rc"
            else
                printf '%s' "$p" >"$race_dir/$i.path"
                echo 1 >"$race_dir/$i.rc"
            fi
        ) &
        racers+=("$!")
    done
    # Only the racers: a bare `wait` would also wait on bats' own timeout
    # watchdog and burn the full 300s (#2054).
    wait "${racers[@]}"

    local rc1 rc2
    rc1=$(cat "$race_dir/1.rc")
    rc2=$(cat "$race_dir/2.rc")
    # Exactly one winner — never two, never zero.
    [ "$((rc1 + rc2))" -eq 1 ]

    local winner loser
    if [ "$rc1" -eq 0 ]; then
        winner=1
        loser=2
    else
        winner=2
        loser=1
    fi

    # Winner got the shared fallback path; the loser printed nothing.
    [ "$(cat "$race_dir/$winner.path")" = "$fallback" ]
    [ ! -s "$race_dir/$loser.path" ]

    # The winner's file is intact — the loser neither truncated it nor
    # appended to it — and still carries mktemp-equivalent 0600 bits.
    [ -f "$fallback" ]
    [ ! -L "$fallback" ]
    run stat -c '%a' "$fallback"
    assert_output "600"
    run cat "$fallback"
    assert_output "racer-$winner"
    rm -f "$fallback"
}

# ---------------------------------------------------------------------------
# gh_pr_review() temp-file failure + cascading cleanup (issue #1283)
#
# The allocator itself is covered above; these drive the *public entry point*
# far enough to hit the three guarded assignments and prove that (a) it aborts
# with the documented stderr message and (b) the `rm -f` cascade really removes
# the already-allocated files instead of leaking them (codex review, PR #1284).
#
# Everything before the temp-file block (CLI presence, auth, repo/PR
# resolution, metadata fetch, state preflight) is bypassed by redefining the
# internal helpers in the test body — `run` executes in the same shell, so the
# overrides are what gh_pr_review sees. `mktemp` is then forced to fail so all
# three allocations land on their predictable `$$` fallback paths, and the
# chosen failure site is blocked by squatting that exact path.
# ---------------------------------------------------------------------------

_stub_gh_pr_review_preconditions() {
    _stub_gh_noop # satisfies `command -v gh` and `gh auth status`
    _ai_cli_require() { return 0; }
    _gh_pr_review_resolve_target_repo() { echo "owner/repo"; }
    _gh_pr_review_resolve_pr_number() { echo "1283"; }
    _gh_pr_review_fetch_meta() {
        echo '{"state":"OPEN","isDraft":false,"baseRefName":"main","headRefName":"feat"}'
    }
    _gh_pr_review_preflight_pr_state() { return 0; }
}

@test "gh_pr_review: AI_OUT allocation fails → returns 1 and removes PROMPT_FILE" {
    _source_module
    _stub_gh_pr_review_preconditions
    _stub_mktemp_failing

    local prompt_fb="/tmp/gh-pr-review-prompt.codex.1283.$$"
    local out_fb="/tmp/gh-pr-review-out.$$"
    rm -f "$prompt_fb"
    # Squat the AI_OUT fallback so its noclobber create is refused, while
    # PROMPT_FILE still allocates successfully.
    printf 'squatted\n' >"$out_fb"

    run _gh_pr_review_main --ai codex 1283
    assert_failure 1
    assert_output --partial "Could not create AI output temp file under /tmp"

    # The cleanup cascade must not leak the prompt file it already created.
    [ ! -e "$prompt_fb" ]
    # ...and must not have clobbered the squatted path either.
    run cat "$out_fb"
    assert_output "squatted"
    rm -f "$out_fb"
}

@test "gh_pr_review: BODY_FILE allocation fails → returns 1 and removes PROMPT_FILE + AI_OUT" {
    _source_module
    _stub_gh_pr_review_preconditions
    _stub_mktemp_failing

    local prompt_fb="/tmp/gh-pr-review-prompt.codex.1283.$$"
    local out_fb="/tmp/gh-pr-review-out.$$"
    local body_fb="/tmp/gh-pr-review-body.$$"
    rm -f "$prompt_fb" "$out_fb"
    printf 'squatted\n' >"$body_fb"

    run _gh_pr_review_main --ai codex 1283
    assert_failure 1
    assert_output --partial "Could not create comment body temp file under /tmp"

    [ ! -e "$prompt_fb" ]
    [ ! -e "$out_fb" ]
    run cat "$body_fb"
    assert_output "squatted"
    rm -f "$body_fb"
}

# ---------------------------------------------------------------------------
# gh_pr_review() interrupt cleanup (issue #1286 item 2)
#
# Ctrl-C used to unwind the function outright, so none of the `rm -f`
# cascades ran and PROMPT_FILE / AI_OUT / BODY_FILE leaked into /tmp. The
# INT/TERM trap must (a) delete all three — plus the AI CLI's stderr
# capture, moved into the caller's scope by issue #1294 — (b) reset itself
# at every return, since this function is sourced into the user's
# *interactive* shell (a leaked handler would override their Ctrl-C at the
# prompt), and (c) surface 130 to the caller in both shells (#1294).
#
# The harness runs gh_pr_review in a real, separate process group: bash
# sets SIGINT to SIG_IGN for `&`-backgrounded children and then refuses to
# trap it, so a plain `&` would make the test silently vacuous. `setsid
# --fork` returns immediately and leaves the run signalable as a group,
# which is what a terminal Ctrl-C actually does.
# ---------------------------------------------------------------------------

# Stage stub CLIs plus a harness script that drives gh_pr_review to Step 5
# and blocks there with all three temp files allocated. `mktemp` is forced
# to fail so the three land on their deterministic `$$` fallback paths —
# the harness reports its own PID so the test can compute them.
# Args: $1 = shell to run the harness under (bash|zsh); $2 = `post` to block
# in the Step 6 `gh pr comment` instead of the CLI run (#2382: the post stage
# is a function boundary on the signal path).
# Sets: _HARNESS_PID, _HARNESS_PROMPT_FB, _HARNESS_OUT_FB, _HARNESS_BODY_FB,
# _HARNESS_STDERR_FB.
_interrupt_harness_start() {
    local shell_bin="$1"
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    printf '#!/bin/sh\nexit 1\n' >"$stub_dir/mktemp"
    local marker="$TEST_TEMP_HOME/codex-started"
    rm -f "$marker"
    if [ "${2-}" = post ]; then
        # The CLI answers at once; `gh pr comment` announces itself and blocks.
        printf '#!/bin/sh\ncat >/dev/null\necho "Verdict: LGTM"\n' >"$stub_dir/codex"
        cat >"$stub_dir/gh" <<EOF
#!/bin/sh
case "\$*" in *comment*) : >"$marker"; sleep 30 ;; esac
exit 0
EOF
    else
        printf '#!/bin/sh\nexit 0\n' >"$stub_dir/gh"
        # The fake CLI announces itself, then blocks — that is the window in
        # which the interrupt has to arrive.
        cat >"$stub_dir/codex" <<EOF
#!/bin/sh
: >"$marker"
sleep 30
EOF
    fi
    chmod +x "$stub_dir/gh" "$stub_dir/mktemp" "$stub_dir/codex"

    local pidfile="$TEST_TEMP_HOME/harness.pid"
    local harness="$TEST_TEMP_HOME/harness.sh"
    rm -f "$pidfile"
    cat >"$harness" <<EOF
export DOTFILES_FORCE_INIT=1
export PATH="$stub_dir:\$PATH"
. "${_BATS_REAL_DOTFILES_ROOT}/shell-common/functions/gh_pr_review.sh"
_ai_cli_require() { return 0; }
_gh_pr_review_resolve_target_repo() { echo "owner/repo"; }
_gh_pr_review_resolve_pr_number() { echo "1286"; }
_gh_pr_review_fetch_meta() {
    echo '{"state":"OPEN","isDraft":false,"baseRefName":"main","headRefName":"feat"}'
}
_gh_pr_review_preflight_pr_state() { return 0; }
echo \$\$ >"$pidfile"
_gh_pr_review_main --ai codex 1286
echo "FUNC-RC=\$?"
EOF
    _HARNESS_OUT="$TEST_TEMP_HOME/harness.out"

    setsid --fork "$shell_bin" "$harness" </dev/null \
        >"$TEST_TEMP_HOME/harness.out" 2>&1

    local i
    for i in $(seq 1 150); do
        [ -f "$marker" ] && break
        sleep 0.1
    done
    [ -f "$marker" ]

    _HARNESS_PID=$(cat "$pidfile")
    [ -n "$_HARNESS_PID" ]
    _HARNESS_PROMPT_FB="/tmp/gh-pr-review-prompt.codex.1286.$_HARNESS_PID"
    _HARNESS_OUT_FB="/tmp/gh-pr-review-out.$_HARNESS_PID"
    _HARNESS_BODY_FB="/tmp/gh-pr-review-body.$_HARNESS_PID"
    # The AI CLI's stderr capture (issue #1294): allocated by gh_pr_review
    # itself, not by _ai_cli_run, so the handler can reach it.
    _HARNESS_STDERR_FB="/tmp/gh-pr-review-stderr.codex.$_HARNESS_PID"
}

# Deliver SIGINT to the whole harness process group (what a terminal
# Ctrl-C does) and wait for the run to finish unwinding.
_interrupt_harness_interrupt() {
    local pgid
    pgid=$(ps -o pgid= -p "$_HARNESS_PID" | tr -d ' ')
    [ -n "$pgid" ]
    kill -INT "-$pgid"
    local i
    for i in $(seq 1 150); do
        kill -0 "$_HARNESS_PID" 2>/dev/null || break
        sleep 0.1
    done
    ! kill -0 "$_HARNESS_PID" 2>/dev/null
}

@test "bash: SIGINT mid-run removes PROMPT_FILE + AI_OUT + BODY_FILE + stderr file" {
    command -v setsid >/dev/null 2>&1 || skip "setsid (util-linux) not available"
    _source_module
    _interrupt_harness_start bash

    # Precondition: the run really did allocate all four before we signal.
    [ -f "$_HARNESS_PROMPT_FB" ]
    [ -f "$_HARNESS_OUT_FB" ]
    [ -f "$_HARNESS_BODY_FB" ]
    [ -f "$_HARNESS_STDERR_FB" ]

    _interrupt_harness_interrupt

    [ ! -e "$_HARNESS_PROMPT_FB" ]
    [ ! -e "$_HARNESS_OUT_FB" ]
    [ ! -e "$_HARNESS_BODY_FB" ]
    # Issue #1294: the CLI's stderr capture used to be a local of
    # _ai_cli_run, invisible to the handler, and leaked on Ctrl-C.
    [ ! -e "$_HARNESS_STDERR_FB" ]

    # The run must abort, not resume: Step 7's report would mean Step 6
    # built and posted a PR comment from files the handler just deleted.
    run cat "$_HARNESS_OUT"
    refute_output --partial "[OK] PR #1286 reviewed"
    # bash propagates the handler's `return 130` (128 + SIGINT) as the
    # function's status, so callers can tell an interrupt from a success.
    assert_output --partial "FUNC-RC=130"
}

@test "zsh: SIGINT mid-run removes PROMPT_FILE + AI_OUT + BODY_FILE + stderr file" {
    # The function runs under `emulate -L sh` in zsh; the trap action is a
    # plain `rm -f` + `return`, but "should be fine" is not evidence.
    command -v setsid >/dev/null 2>&1 || skip "setsid (util-linux) not available"
    command -v zsh >/dev/null 2>&1 || skip "zsh not available"
    _source_module
    _interrupt_harness_start zsh

    [ -f "$_HARNESS_PROMPT_FB" ]
    [ -f "$_HARNESS_OUT_FB" ]
    [ -f "$_HARNESS_BODY_FB" ]
    [ -f "$_HARNESS_STDERR_FB" ]

    _interrupt_harness_interrupt

    [ ! -e "$_HARNESS_PROMPT_FB" ]
    [ ! -e "$_HARNESS_OUT_FB" ]
    [ ! -e "$_HARNESS_BODY_FB" ]
    [ ! -e "$_HARNESS_STDERR_FB" ]

    run cat "$_HARNESS_OUT"
    refute_output --partial "[OK] PR #1286 reviewed"
    # Issue #1294: zsh used to report 0 here. It drops a trap's `return`
    # when the interrupt lands on a subshell that is being *evaluated as a
    # condition* — the old `if ! ( … | tee … ); then`. Step 5 now runs the
    # subshell standalone and reads `$?` on the next line, which propagates
    # the handler's 130 in zsh exactly as it always did in bash.
    assert_output --partial "FUNC-RC=130"
}

@test "bash/zsh: SIGINT during the Step 6 post stage aborts with 130 and cleans up (#2382)" {
    command -v setsid >/dev/null 2>&1 || skip "setsid (util-linux) not available"
    _source_module
    local sh
    for sh in bash zsh; do
        command -v "$sh" >/dev/null 2>&1 || continue
        _interrupt_harness_start "$sh" post
        [ -f "$_HARNESS_PROMPT_FB" ]
        [ -f "$_HARNESS_BODY_FB" ]
        _interrupt_harness_interrupt
        [ ! -e "$_HARNESS_PROMPT_FB" ]
        [ ! -e "$_HARNESS_OUT_FB" ]
        [ ! -e "$_HARNESS_BODY_FB" ]
        [ ! -e "$_HARNESS_STDERR_FB" ]
        run cat "$_HARNESS_OUT"
        refute_output --partial "[OK] PR #1286 reviewed"
        assert_output --partial "FUNC-RC=130"
    done
}

@test "bash: INT/TERM traps do not leak to the caller after a successful run" {
    # gh_pr_review is called directly (not via `run`) so the traps it sets
    # are visible in this very shell — `run` would hide them in a subshell
    # and make the assertion vacuous.
    _source_module
    _stub_gh_pr_review_preconditions
    local stub_dir="$TEST_TEMP_HOME/bin"
    printf '#!/bin/sh\necho "[PRAISE] a.sh:1 — ok"\necho "Verdict: LGTM"\nexit 0\n' >"$stub_dir/codex"
    chmod +x "$stub_dir/codex"

    local before after rc=0
    before=$(trap -p INT; trap -p TERM)
    _gh_pr_review_main --ai codex --no-post-comment 1283 >/dev/null 2>&1 || rc=$?
    after=$(trap -p INT; trap -p TERM)

    [ "$rc" -eq 0 ]
    [ "$before" = "$after" ]
    case "$after" in *PROMPT_FILE*) false ;; esac
}

@test "bash: INT/TERM traps do not leak to the caller on an early-failure return" {
    _source_module
    _stub_gh_pr_review_preconditions
    _stub_mktemp_failing

    local prompt_fb="/tmp/gh-pr-review-prompt.codex.1283.$$"
    local out_fb="/tmp/gh-pr-review-out.$$"
    rm -f "$prompt_fb"
    # Squat the AI_OUT fallback so the run aborts after the trap is armed.
    printf 'squatted\n' >"$out_fb"

    local before after rc=0
    before=$(trap -p INT; trap -p TERM)
    _gh_pr_review_main --ai codex 1283 >/dev/null 2>&1 || rc=$?
    after=$(trap -p INT; trap -p TERM)

    [ "$rc" -eq 1 ]
    [ "$before" = "$after" ]
    case "$after" in *PROMPT_FILE*) false ;; esac
    rm -f "$out_fb" "$prompt_fb"
}

# ---------------------------------------------------------------------------
# gh_pr_review() cleanup under caller `set -e` (codex review, issue #1294
# follow-up)
#
# The Step 5 fix above (standalone subshell + `$?` on the next line) made a
# real, non-interrupt AI-CLI failure errexit-unsafe: with the caller's shell
# under `set -e`, the subshell's non-zero status — read as a bare compound
# command, not guarded by `if`/`&&`/`||` — used to abort the shell right
# there, skipping `_gh_pr_review_disarm_trap` and every `rm -f` below it.
# `gh_pr_review` now saves/restores `-e` around just that one statement.
# Bats' own test-body semantics make a bare failing call untestable
# in-process (the same errexit machinery that's under test would end the
# test itself before any post-call assertion runs) — so, like the SIGINT
# tests above, this drives gh_pr_review from a real subprocess and checks
# survivorship on disk instead of via `$?` in this process.
# ---------------------------------------------------------------------------

@test "bash: real CLI failure under caller's set -e still cleans up temp files" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    printf '#!/bin/sh\nexit 0\n' >"$stub_dir/gh"
    printf '#!/bin/sh\nexit 1\n' >"$stub_dir/mktemp"
    printf '#!/bin/sh\necho boom >&2\nexit 4\n' >"$stub_dir/codex"
    chmod +x "$stub_dir/gh" "$stub_dir/mktemp" "$stub_dir/codex"

    local pidfile="$TEST_TEMP_HOME/errexit-harness.pid"
    local harness="$TEST_TEMP_HOME/errexit-harness.sh"
    rm -f "$pidfile"
    cat >"$harness" <<EOF
set -e
export DOTFILES_FORCE_INIT=1
export PATH="$stub_dir:\$PATH"
. "${_BATS_REAL_DOTFILES_ROOT}/shell-common/functions/gh_pr_review.sh"
_ai_cli_require() { return 0; }
_gh_pr_review_resolve_target_repo() { echo "owner/repo"; }
_gh_pr_review_resolve_pr_number() { echo "1294"; }
_gh_pr_review_fetch_meta() {
    echo '{"state":"OPEN","isDraft":false,"baseRefName":"main","headRefName":"feat"}'
}
_gh_pr_review_preflight_pr_state() { return 0; }
echo \$\$ >"$pidfile"
_gh_pr_review_main --ai codex --no-post-comment 1294
EOF

    run bash "$harness"
    # Before the fix: `set -e` aborted mid-function, so the CLI's own exit
    # code (4) never made it back out through `return "$_rc"` — the shell
    # just died with whatever status the aborting subshell carried, which
    # is indistinguishable from this at the `run` level. The real signal is
    # cleanup, checked below: with the bug, none of it ran.
    assert_failure 4

    local pid prompt_fb out_fb body_fb stderr_fb
    pid=$(cat "$pidfile")
    [ -n "$pid" ]
    prompt_fb="/tmp/gh-pr-review-prompt.codex.1294.$pid"
    out_fb="/tmp/gh-pr-review-out.$pid"
    body_fb="/tmp/gh-pr-review-body.$pid"
    stderr_fb="/tmp/gh-pr-review-stderr.codex.$pid"

    [ ! -e "$prompt_fb" ]
    [ ! -e "$out_fb" ]
    [ ! -e "$body_fb" ]
    # stderr file is deliberately kept on a genuine CLI failure (existing
    # behaviour, unrelated to this fix) — assert it exists, not that it's
    # gone, then clean it up ourselves.
    [ -e "$stderr_fb" ]
    rm -f "$prompt_fb" "$out_fb" "$body_fb" "$stderr_fb"
}

# ---------------------------------------------------------------------------
# Token estimator (issue #1474: takes a byte count, not a path)
# ---------------------------------------------------------------------------

@test "estimate_tokens: tiny byte count rounds up to floor 1000" {
    _source_module
    run _ai_cli_estimate_tokens 2
    assert_success
    assert_output "1000"
}

@test "estimate_tokens: large byte count rounds to nearest 500" {
    _source_module
    # 12 000 bytes / 4 = 3000, already on a 500 boundary — exact, not a range.
    run _ai_cli_estimate_tokens 12000
    assert_success
    assert_output "3000"
}

# ---------------------------------------------------------------------------
# Token estimate is decoupled from PROMPT_FILE's lifetime (issue #1474)
# See gh_pr_review.sh — the measurement moved to just after the prompt is
# built; that comment is the single home for why.
# ---------------------------------------------------------------------------

@test "gh_pr_review: PROMPT_FILE vanishing before Step 6 does not zero the token estimate" {
    _source_module
    _stub_gh_pr_review_preconditions
    _gh_pr_review_resolve_pr_number() { echo "1474"; }
    # A prompt far above the floor, so a regression to the old
    # re-read-from-disk path is unmistakable (30000 vs 1000).
    _gh_pr_review_build_prompt() {
        yes "abcd1234" | head -c 120000 >"$2"
    }
    # Capture the tokens argument ($5) Step 6 hands the body builder — the
    # value that ends up in the PR comment's ai-metrics footer.
    local tokfile="$TEST_TEMP_HOME/tokens.txt"
    _gh_pr_review_build_comment_body() { printf '%s\n' "$5" >"$tokfile"; }

    # Wrap the SSOT naming function (issue #1276) instead of duplicating
    # its template in the stub below — a hardcoded duplicate glob would
    # silently no-op (and this test would still pass) if the template ever
    # changes (issue #1502). The wrapper records whatever path the real
    # function allocates, so the stub can delete that exact path.
    eval "$(declare -f _ai_cli_mktemp_prompt | sed "1s/^_ai_cli_mktemp_prompt/_gh_pr_review_mktemp_prompt_real/")"
    local pathfile="$TEST_TEMP_HOME/promptfile_path.txt"
    _ai_cli_mktemp_prompt() {
        local p
        p=$(_gh_pr_review_mktemp_prompt_real "$@") || return 1
        printf '%s\n' "$p" >"$pathfile"
        printf '%s\n' "$p"
    }

    # `_stub_gh_noop` (via the preconditions helper) already created this
    # directory and put it on PATH.
    local stub_dir="$TEST_TEMP_HOME/bin"
    # Proof the deletion actually happened, so the test itself cannot
    # silently stop reproducing the #1474 symptom.
    local deleted_marker="$TEST_TEMP_HOME/prompt_actually_deleted.marker"
    # The CLI itself succeeds, but the prompt file is gone by the time it
    # returns — the #1474 symptom, root cause still open.
    cat >"$stub_dir/codex" <<EOF
#!/bin/sh
prompt_path=\$(cat "$pathfile" 2>/dev/null)
if [ -e "\$prompt_path" ]; then
    rm -f "\$prompt_path"
    [ ! -e "\$prompt_path" ] && : >"$deleted_marker"
fi
echo "[PRAISE] a.sh:1 — ok"
echo "Verdict: LGTM"
exit 0
EOF
    chmod +x "$stub_dir/codex"

    run _gh_pr_review_main --ai codex --no-post-comment 1474
    assert_success

    # If this doesn't exist, the stub never actually deleted PROMPT_FILE —
    # the test would be a false positive.
    [ -e "$deleted_marker" ]

    # 120 000 bytes / 4 = 30 000 tokens — the size measured before the file
    # disappeared, not the floor-1000 fallback.
    run cat "$tokfile"
    assert_output "30000"
}

@test "gh_pr_review: unreadable prompt file at measure time warns instead of silently reporting 0" {
    _source_module
    _stub_gh_pr_review_preconditions
    _gh_pr_review_resolve_pr_number() { echo "1474"; }
    # Report success while leaving no file behind — the only way the early
    # measurement can fail, and the case the old `|| echo 0` hid.
    _gh_pr_review_build_prompt() {
        rm -f "$2"
        return 0
    }

    # No codex stub is needed: Step 5 redirects the (now missing) prompt file
    # into the CLI, so the run aborts at the redirection before any binary is
    # execed. This test asserts only that the warning fired first.
    run _gh_pr_review_main --ai codex --no-post-comment 1474
    assert_output --partial "Could not read prompt file for the token estimate"
}

# ---------------------------------------------------------------------------
# Comment body builder — required SSOT markers
# ---------------------------------------------------------------------------

@test "build_comment_body: contains ai-review + ai-metrics markers" {
    _source_module
    local out="$TEST_TEMP_HOME/body.md"
    local ai_out="$TEST_TEMP_HOME/ai-out.txt"
    printf '[BLOCKER] foo.sh:1 — bar\n' >"$ai_out"
    _gh_pr_review_build_comment_body "$out" codex thorough "$ai_out" 2500 2.5 7
    run cat "$out"
    assert_success
    assert_output --partial "AI Review · codex · --review=thorough"
    # A non-default preset names itself in the marker (gh-verify-skills#56) —
    # without that field two presets of one AI write the same marker and the
    # second review reads as a duplicate of the first.
    assert_output --partial "<!-- ai-review:codex:thorough -->"
    assert_output --partial "<!-- /ai-review:codex:thorough -->"
    assert_output --partial "<!-- ai-metrics:gh-pr-review -->"
    assert_output --partial "📊 ~2500 tokens · 👤 ~2.5 h · 🤖 ~7 min"
    assert_output --partial "[BLOCKER] foo.sh:1"
}

# #1564: the marker is a claim about ONE commit. Both markers carry the sha,
# because devx_pr_review_all_lane_block requires the open AND close tag to
# match before it harvests a block.
@test "build_comment_body: an 8th arg tags both markers with the head sha" {
    _source_module
    local out="$TEST_TEMP_HOME/body.md"
    local ai_out="$TEST_TEMP_HOME/ai-out.txt"
    printf 'Verdict: BLOCKING\n' >"$ai_out"
    _gh_pr_review_build_comment_body "$out" codex thorough "$ai_out" 2500 2.5 7 \
        0000111122223333
    run cat "$out"
    assert_success
    assert_output --partial "<!-- ai-review:codex:thorough:0000111122223333 -->"
    assert_output --partial "<!-- /ai-review:codex:thorough:0000111122223333 -->"
}

# gh-verify-skills#56: the `default` preset's marker is UNCHANGED, byte for
# byte. This is the backward-compatibility claim the whole preset extension
# rests on — every ai-review comment already on a live PR was written by a
# default-preset run, and `devx_pr_review_all_lane_block <ai> <sha> <login>`
# must keep resolving it.
@test "build_comment_body (#56): the default preset keeps the 2-field marker" {
    _source_module
    local out="$TEST_TEMP_HOME/body.md"
    local ai_out="$TEST_TEMP_HOME/ai-out.txt"
    printf 'Verdict: LGTM\n' >"$ai_out"
    _gh_pr_review_build_comment_body "$out" codex default "$ai_out" 2500 1.0 7 \
        0000111122223333
    run cat "$out"
    assert_success
    assert_output --partial "<!-- ai-review:codex:0000111122223333 -->"
    assert_output --partial "<!-- /ai-review:codex:0000111122223333 -->"
    refute_output --partial "<!-- ai-review:codex:default"
}

# The writer and the reader are one wire format: what gh:pr-review posts is
# what devx:pr-review-all harvests. A test that only checks the string the
# writer emits cannot catch the two drifting apart, which is the defect class
# this marker has already produced once.
@test "build_comment_body (#56): each preset's marker is harvested by its own lane" {
    _source_module
    # shellcheck disable=SC1090
    source "${DOTFILES_ROOT:?}/shell-common/lib/devx_pr_review_all.sh"
    local out="$TEST_TEMP_HOME/body.md"
    local ai_out="$TEST_TEMP_HOME/ai-out.txt"
    local bodies

    printf 'Verdict: CONCERNS\n' >"$ai_out"
    _gh_pr_review_build_comment_body "$out" opencode default "$ai_out" 2500 1.0 7 deadbeef
    printf 'Verdict: BLOCKING\n' >"$ai_out"
    _gh_pr_review_build_comment_body "$out.2" opencode thorough "$ai_out" 2500 2.5 7 deadbeef
    bodies=$(cat "$out" "$out.2" | jq -Rs '[{user: {login: "pipeline-bot"}, body: .}]')

    _harvest() {
        printf '%s\n' "$bodies" |
            devx_pr_review_all_lane_block opencode deadbeef pipeline-bot "$1" |
            devx_pr_review_all_verdict
    }
    assert_equal "$(_harvest default)" "concerns"
    assert_equal "$(_harvest thorough)" "blocking"
}

# An unreadable headRefOid must not produce a dangling `codex:` tag that
# claims a freshness it cannot prove — fall back to the pre-#1564 form.
@test "build_comment_body: an empty head sha falls back to the unsuffixed marker" {
    _source_module
    local out="$TEST_TEMP_HOME/body.md"
    local ai_out="$TEST_TEMP_HOME/ai-out.txt"
    printf 'Verdict: LGTM\n' >"$ai_out"
    _gh_pr_review_build_comment_body "$out" codex thorough "$ai_out" 2500 2.5 7 ""
    run cat "$out"
    assert_success
    assert_output --partial "<!-- ai-review:codex:thorough -->"
    refute_output --partial "<!-- ai-review:codex:thorough: -->"
}

# The sha must actually reach the builder from the consolidated `gh pr view`
# — a marker tagged from a field the fetch never asks for is the #1564 gap.
@test "fetch_meta: the consolidated PR view asks for headRefOid" {
    _source_module
    gh() { printf '%s\n' "$*"; }
    run _gh_pr_review_fetch_meta 42 acme/widget
    assert_success
    assert_output --partial "--json state,isDraft,baseRefName,headRefName,headRefOid"
}

@test "human_h baseline: each preset returns the documented value" {
    _source_module
    run _gh_pr_review_human_h quick;       assert_output "0.3"
    run _gh_pr_review_human_h default;     assert_output "1.0"
    run _gh_pr_review_human_h thorough;    assert_output "2.5"
    run _gh_pr_review_human_h security;    assert_output "1.5"
    run _gh_pr_review_human_h performance; assert_output "1.5"
}

# ---------------------------------------------------------------------------
# Post-comment guards (skip paths) + soft-fail
# ---------------------------------------------------------------------------

@test "post_comment: --no-post-comment (post=0) → skipped, exit 0" {
    _source_module
    local body="$TEST_TEMP_HOME/body.md"
    printf 'body\n' >"$body"
    run _gh_pr_review_post_comment 99 owner/repo "$body" 0
    assert_success
    assert_output --partial "skipped (--no-post-comment)"
}

@test "post_comment: GH_DISABLE_AI_METRICS=1 → entire comment skipped, exit 0" {
    _source_module
    local body="$TEST_TEMP_HOME/body.md"
    printf 'body\n' >"$body"
    GH_DISABLE_AI_METRICS=1 run _gh_pr_review_post_comment 99 owner/repo "$body" 1
    assert_success
    assert_output --partial "skipped (GH_DISABLE_AI_METRICS=1)"
}

@test "post_comment: gh failure → soft-fail exit 0 + [WARN] line" {
    _source_module
    # Stage a stub `gh` that always fails so the post step exercises its
    # soft-fail branch. The function must NOT propagate the non-zero
    # exit — the AI output is already on the user's stdout.
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/gh" <<'EOF'
#!/bin/sh
echo "simulated gh failure" >&2
exit 1
EOF
    chmod +x "$stub_dir/gh"
    local body="$TEST_TEMP_HOME/body.md"
    printf 'body\n' >"$body"
    PATH="$stub_dir:$PATH" run _gh_pr_review_post_comment 99 owner/repo "$body" 1
    assert_success
    assert_output --partial "[WARN] post failed"
}

@test "post_comment: gh success → URL returned, exit 0" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/gh" <<'EOF'
#!/bin/sh
echo "https://github.com/owner/repo/pull/99#issuecomment-1"
exit 0
EOF
    chmod +x "$stub_dir/gh"
    local body="$TEST_TEMP_HOME/body.md"
    printf 'body\n' >"$body"
    PATH="$stub_dir:$PATH" run _gh_pr_review_post_comment 99 owner/repo "$body" 1
    assert_success
    assert_output --partial "issuecomment-1"
}

# ---------------------------------------------------------------------------
# _ai_cli_run — agy transport (issue #1244 / PR #1245 review; moved
# from the `--print <value>` argv path to `--input-format stream-json` on
# stdin in issue #1761, which removed the MAX_ARG_STRLEN ceiling)
# ---------------------------------------------------------------------------

# Stub `agy` so the run_ai dispatcher can exercise the stream-json stdin
# transport without invoking the real Antigravity CLI. Mirrors the real CLI's
# NDJSON contract: reads {"event":"user","message":{"content":...}} from
# stdin, writes an `init` line then a `result` line whose `response` echoes
# the prompt back — so tests can prove the whole prompt round-trips. Its own
# argv lands in $AGY_STUB_ARGV so tests can prove nothing went through argv.
_stub_agy_echo() {
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    export AGY_STUB_ARGV="$TEST_TEMP_HOME/agy-argv.txt"
    : >"$AGY_STUB_ARGV"
    cat >"$stub_dir/agy" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >"$AGY_STUB_ARGV"
printf '{"event":"init","conversation_id":"stub"}\n'
printf '{"event":"step_update","step_update":{"state":"DONE"}}\n'
jq -c '{event:"result",result:{status:"SUCCESS",response:("agy reviewed: " + .message.content)}}'
EOF
    chmod +x "$stub_dir/agy"
    export PATH="$stub_dir:$PATH"
}

@test "run_ai agy: prompt goes to stdin as stream-json, never as an argv value" {
    _source_module
    _stub_agy_echo
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"
    run _ai_cli_run agy "$f"
    assert_success
    # The `result` event's `response` is what reaches the PR comment body.
    assert_output "agy reviewed: review this diff"
    run cat "$AGY_STUB_ARGV"
    assert_output --partial "--input-format stream-json"
    assert_output --partial "--output-format stream-json"
    refute_output --partial "review this diff"
}

@test "run_ai agy: prompt over MAX_ARG_STRLEN (131072 bytes) still reaches agy (#1761)" {
    _source_module
    _stub_agy_echo
    local f="$TEST_TEMP_HOME/big.txt"
    # 131746 bytes — the size observed live on the 62-file PR that produced
    # `prompt 131746B > 131072B argv limit` and no review at all.
    local size=131746 prefix="agy reviewed: "
    head -c "$size" /dev/zero | tr '\0' 'x' >"$f"
    run _ai_cli_run agy "$f"
    assert_success
    # The stub's prefix + the whole prompt — proves nothing was truncated.
    # Derived from $prefix/$size rather than hardcoded so changing either
    # does not turn this into a bare `131760 != 131755`.
    [ "${#output}" -eq $((${#prefix} + size)) ]
}

@test "run_ai agy: unreadable prompt file → fails, does not silently swallow the read error" {
    _source_module
    _stub_agy_echo
    local f="$TEST_TEMP_HOME/unreadable.txt"
    printf 'x' >"$f"
    chmod 000 "$f"
    run _ai_cli_run agy "$f"
    assert_failure
    refute_output --partial "agy reviewed"
    chmod 644 "$f" # restore so bats can clean up TEST_TEMP_HOME
}

@test "run_ai agy: ERROR result with a ZERO exit still fails — status, not exit code, is the signal" {
    # PR #1765 codex BLOCKER: agy exiting 0 on a non-SUCCESS stream result
    # would have posted an empty review as a passing lane.
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/agy" <<'EOF'
#!/bin/sh
cat >/dev/null
printf '{"event":"init","conversation_id":"stub"}\n'
printf '{"event":"result","result":{"status":"ERROR","response":"","error":"context window exceeded"}}\n'
exit 0
EOF
    chmod +x "$stub_dir/agy"
    export PATH="$stub_dir:$PATH"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"
    run _ai_cli_run agy "$f"
    assert_failure
    assert_output --partial "context window exceeded"
    assert_output --partial "status=ERROR"
}

@test "run_ai agy: stream-json ERROR result surfaces its cause (it lands on stdout, not stderr)" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/agy" <<'EOF'
#!/bin/sh
cat >/dev/null
printf '{"event":"init","conversation_id":"stub"}\n'
printf '{"event":"result","result":{"status":"ERROR","response":"","error":"model quota exhausted"}}\n'
exit 1
EOF
    chmod +x "$stub_dir/agy"
    export PATH="$stub_dir:$PATH"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"
    run _ai_cli_run agy "$f"
    assert_failure 1
    assert_output --partial "model quota exhausted"
}

@test "run_ai agy: agy's own exit code survives the single-pass stream parse (#1765)" {
    # PR #1765 agy FOLLOW-UP collapsed the two stream jq passes into one that
    # also fails on non-SUCCESS. The failure summary prints "exit $_rc"
    # verbatim, so that one program must not flatten agy's real exit code to
    # a generic 1 — 3 here is distinguishable from the jq fallback.
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/agy" <<'EOF'
#!/bin/sh
cat >/dev/null
printf '{"event":"result","result":{"status":"ERROR","error":"upstream 503"}}\n'
exit 3
EOF
    chmod +x "$stub_dir/agy"
    export PATH="$stub_dir:$PATH"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"
    run _ai_cli_run agy "$f"
    assert_failure 3
    assert_output --partial "(exit 3)"
    assert_output --partial "upstream 503"
}

# ---------------------------------------------------------------------------
# Empty review guard (issue #2084): a CLI that exits 0 with no review text
# must fail the lane and post nothing — a marker-only comment would read as
# "already reviewed" to the review-all aggregation / duplicate guard.
# ---------------------------------------------------------------------------

# agy stub reporting SUCCESS with an empty `response` and exit 0 — the
# headless permission-denied shape observed on dEitY719/equinest#595.
_stub_agy_empty_success() {
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/agy" <<'STUB'
#!/bin/sh
cat >/dev/null
printf '{"event":"init","conversation_id":"stub"}\n'
printf '{"event":"result","result":{"status":"SUCCESS","response":""}}\n'
exit 0
STUB
    chmod +x "$stub_dir/agy"
    export PATH="$stub_dir:$PATH"
}

# gh stub for a full gh_pr_review run: answers the meta fetch with an open
# PR, and appends every invocation to $GH_STUB_LOG so a test can count
# `pr comment` posts.
_stub_gh_full_flow() {
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    export GH_STUB_LOG="$TEST_TEMP_HOME/gh-calls.log"
    : >"$GH_STUB_LOG"
    cat >"$stub_dir/gh" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >>"$GH_STUB_LOG"
case "$1 $2" in
"pr view")
    printf '{"state":"OPEN","isDraft":false,"baseRefName":"main","headRefName":"feat","headRefOid":"abc123"}\n'
    ;;
"pr comment")
    printf 'https://github.com/owner/repo/pull/7#issuecomment-1\n'
    ;;
esac
exit 0
STUB
    chmod +x "$stub_dir/gh"
    export PATH="$stub_dir:$PATH"
    git init -q "$TEST_TEMP_HOME/repo"
    git -C "$TEST_TEMP_HOME/repo" remote add origin https://github.com/owner/repo.git
    cd "$TEST_TEMP_HOME/repo"
}

@test "run_ai agy: SUCCESS with an empty response fails, naming the cause (#2084)" {
    _source_module
    _stub_agy_empty_success
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"
    run _ai_cli_run agy "$f"
    assert_failure
    assert_output --partial "agy returned SUCCESS with an empty or non-string response"
}

@test "gh_pr_review: agy empty review → non-zero, no PR comment posted (#2084)" {
    # End-to-end for the agy lane: the transport itself now fails (the test
    # above), so this run exits through the `_rc -ne 0` branch and never
    # reaches the empty-review guard — the codex test below covers that.
    _source_module
    _stub_agy_empty_success
    _stub_gh_full_flow
    run _gh_pr_review_main --ai agy 7 origin
    assert_failure
    refute_output --partial "[OK]"
    run grep -c '^pr comment' "$GH_STUB_LOG"
    assert_output "0"
}

@test "gh_pr_review: any CLI exiting 0 with a whitespace-only review is rejected (#2084)" {
    # The guard sits in gh_pr_review itself, not the agy transport, so it
    # covers every --ai lane — codex stands in for "some other CLI".
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    printf '#!/bin/sh\ncat >/dev/null\necho "stub: tool call denied" >&2\nprintf "  \\n\\t\\n"\nexit 0\n' >"$stub_dir/codex"
    chmod +x "$stub_dir/codex"
    _stub_gh_full_flow
    run _gh_pr_review_main --ai codex 7 origin
    assert_failure
    assert_output --partial "External AI CLI 'codex' returned an empty review"
    run grep -c '^pr comment' "$GH_STUB_LOG"
    assert_output "0"
}

@test "gh_pr_review: exit-0 output with no verdict line is not posted as a review (#2248)" {
    # The hermes shape: one in-progress sentence, no findings, no `판정:` /
    # `Verdict:` line. Non-empty, so the #2084 empty guard let it through.
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    printf '#!/bin/sh\ncat >/dev/null\necho "stub: still thinking" >&2\necho "Let me check the restore.sh gate logic and run shellcheck."\nexit 0\n' >"$stub_dir/codex"
    chmod +x "$stub_dir/codex"
    _stub_gh_full_flow
    run _gh_pr_review_main --ai codex 7 origin
    assert_failure
    refute_output --partial "[OK]"
    assert_output --partial "External AI CLI 'codex' returned no verdict line"
    local saved run_out="$output"
    saved=$(printf '%s\n' "$run_out" | sed -n 's/^  full stderr saved to: //p')
    [ -n "$saved" ]
    run cat "$saved"
    assert_output --partial "stub: still thinking"
    rm -f "$saved"
    # The unfinished stdout is kept as well: it may hold real findings.
    saved=$(printf '%s\n' "$run_out" | sed -n 's/^  full stdout saved to: //p')
    [ -n "$saved" ]
    run cat "$saved"
    assert_output --partial "Let me check the restore.sh gate logic"
    rm -f "$saved"
    run grep -c '^pr comment' "$GH_STUB_LOG"
    assert_output "0"
}

@test "gh_pr_review: Korean, fullwidth-colon and dash verdict variants are posted (#2248)" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin" v
    mkdir -p "$stub_dir"
    _stub_gh_full_flow
    for v in '판정: 우려있음' '**판정**： 블로킹' 'Verdict — LGTM' 'Verdict - LGTM'; do
        printf '#!/bin/sh\ncat >/dev/null\necho "[FOLLOW-UP] a.sh:1 — x"\necho "%s"\nexit 0\n' "$v" >"$stub_dir/codex"
        chmod +x "$stub_dir/codex"
        run _gh_pr_review_main --ai codex 7 origin
        assert_success
    done
    run grep -c '^pr comment' "$GH_STUB_LOG"
    assert_output "4"
}

@test "gh_pr_review: empty review keeps the CLI's stderr file — the only clue left (#2084)" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    printf '#!/bin/sh\ncat >/dev/null\necho "stub: tool call denied" >&2\nexit 0\n' >"$stub_dir/codex"
    chmod +x "$stub_dir/codex"
    _stub_gh_full_flow
    run _gh_pr_review_main --ai codex 7 origin
    assert_failure
    local saved
    saved=$(printf '%s\n' "$output" | sed -n 's/^  full stderr saved to: //p')
    [ -n "$saved" ]
    run cat "$saved"
    assert_output --partial "stub: tool call denied"
    rm -f "$saved"
}

@test "run_ai agy: SUCCESS with a non-string response fails with a named cause, not a jq error (#2084)" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/agy" <<'STUB'
#!/bin/sh
cat >/dev/null
printf '{"event":"result","result":{"status":"SUCCESS","response":{"text":"x"}}}\n'
exit 0
STUB
    chmod +x "$stub_dir/agy"
    export PATH="$stub_dir:$PATH"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"
    run _ai_cli_run agy "$f"
    assert_failure
    assert_output --partial "empty or non-string response"
    refute_output --partial "cannot be matched"
}

@test "gh_pr_review: a non-empty review is still posted (#2084 guard is not over-eager)" {
    # Model-authored verdict variant (#2248): the gate must not depend on the
    # prompt template being echoed back, nor on the key opening the line.
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/agy" <<'STUB'
#!/bin/sh
cat >/dev/null
printf '{"event":"result","result":{"status":"SUCCESS","response":"[PRAISE] a.sh:1 — ok\\n**Final verdict: LGTM**"}}\n'
exit 0
STUB
    chmod +x "$stub_dir/agy"
    export PATH="$stub_dir:$PATH"
    _stub_gh_full_flow
    run _gh_pr_review_main --ai agy 7 origin
    assert_success
    assert_output --partial "[OK] PR #7 reviewed by agy"
    run grep -c '^pr comment' "$GH_STUB_LOG"
    assert_output "1"
}

# ---------------------------------------------------------------------------
# _ai_cli_run — opencode transport (issue #1334)
# ---------------------------------------------------------------------------

_stub_opencode_echo() {
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/opencode" <<'EOF'
#!/bin/sh
printf 'opencode args:'
for arg in "$@"; do
    printf ' [%s]' "$arg"
done
printf '\n'
exit 0
EOF
    chmod +x "$stub_dir/opencode"
    export PATH="$stub_dir:$PATH"
}

@test "run_ai opencode: model from env is passed with --model (issue #2007)" {
    _source_module
    _stub_opencode_echo
    export DOTFILES_OPENCODE_REVIEW_MODEL="example-corp/example-model"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    run _ai_cli_run opencode "$f"
    assert_success
    assert_output --partial "opencode args: [run]"
    assert_output --partial "[--model] [example-corp/example-model]"
    # #2575: `opencode run` has no --dir flag; the cwd carries the directory.
    refute_output --partial "[--dir]"
    refute_output --partial "[--file] [$f]"
}

@test "run_ai opencode: model falls back to internal.local.sh parse (issue #2007)" {
    _source_module
    _stub_opencode_echo
    unset DOTFILES_OPENCODE_REVIEW_MODEL
    mkdir -p "$TEST_TEMP_HOME/sc/env"
    printf 'export DOTFILES_OPENCODE_REVIEW_MODEL="example-corp/example-model"\n' \
        >"$TEST_TEMP_HOME/sc/env/internal.local.sh"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    SHELL_COMMON="$TEST_TEMP_HOME/sc" run _ai_cli_run opencode "$f"
    assert_success
    assert_output --partial "[--model] [example-corp/example-model]"
}

@test "run_ai opencode: no model configured skips with a warning (issue #2007)" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir" "$TEST_TEMP_HOME/sc/env"
    cat >"$stub_dir/opencode" <<'EOF'
#!/bin/sh
echo "SHOULD_NOT_RUN"
exit 0
EOF
    chmod +x "$stub_dir/opencode"
    export PATH="$stub_dir:$PATH"
    unset DOTFILES_OPENCODE_REVIEW_MODEL
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    SHELL_COMMON="$TEST_TEMP_HOME/sc" run _ai_cli_run opencode "$f"
    assert_failure 1
    assert_output --partial "DOTFILES_OPENCODE_REVIEW_MODEL is not set"
    refute_output --partial "SHOULD_NOT_RUN"
}

@test "run_ai opencode: --file prompt path lives inside its cwd (issue #1763, #2575)" {
    # opencode-guard rejects, in non-interactive mode, any --file path
    # outside the run directory. Passing the original $prompt_file (always
    # under /tmp/gh-pr-review-prompt.*, a sibling of the private
    # /tmp/gh-pr-review-opencode.* directory) makes opencode unable to read
    # its own prompt and return empty output every time. Since #2575 that
    # directory is the cwd (`opencode run` has no --dir flag).
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/opencode" <<'EOF'
#!/bin/sh
dir=$(pwd -P) file="" prev=""
for arg in "$@"; do
    case "$prev" in
    --dir) echo "REFUSED: Unrecognized flag: --dir" >&2; exit 1 ;;
    --file) file="$arg" ;;
    esac
    prev="$arg"
done
file=$(cd -P "$(dirname "$file")" && pwd)/$(basename "$file")
printf 'dir=%s\n' "$dir"
printf 'file=%s\n' "$file"
case "$file" in
"$dir"/*) cat "$file" ;;
*) echo "REFUSED: file outside dir" >&2; exit 1 ;;
esac
EOF
    chmod +x "$stub_dir/opencode"
    export PATH="$stub_dir:$PATH"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    run _ai_cli_run opencode "$f"
    assert_success
    assert_output --partial "review this diff"
    refute_output --partial "REFUSED"
}

@test "run_ai opencode: invokes opencode regardless of setup mode (#2069)" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/opencode" <<'EOF'
#!/bin/sh
echo "opencode RAN"
exit 0
EOF
    chmod +x "$stub_dir/opencode"
    export PATH="$stub_dir:$PATH"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    run _ai_cli_run opencode "$f"
    assert_success
    assert_output --partial "opencode RAN"
    refute_output --partial "internal-PC"
}

@test "run_ai opencode: relative writes are isolated outside caller working tree" {
    _source_module
    local repo="$TEST_TEMP_HOME/repo"
    mkdir -p "$repo"
    git -C "$repo" init -q
    git -C "$repo" config user.email "test@example.com"
    git -C "$repo" config user.name "Test User"
    printf 'before\n' >"$repo/tracked.txt"
    git -C "$repo" add tracked.txt
    git -C "$repo" commit -q -m "seed"

    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/opencode" <<'EOF'
#!/bin/sh
dir=$(pwd)
printf 'opencode dir: %s\n' "$dir"
printf 'agent write\n' >"$dir/tracked.txt"
echo "review output"
exit 0
EOF
    chmod +x "$stub_dir/opencode"
    export PATH="$stub_dir:$PATH"

    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    (
        cd "$repo"
        run _ai_cli_run opencode "$f"
        assert_success
        assert_output --partial "review output"
        assert_equal "$(cat tracked.txt)" "before"
        dir="$(printf '%s\n' "$output" | sed -n 's/^opencode dir: //p')"
        [ -n "$dir" ]
        [ ! -d "$dir" ]
    )
}

# ---------------------------------------------------------------------------
# _ai_cli_run — hermes transport (issue #1377, corrected in #1452:
# hermes has no `exec` subcommand — the one-shot flag is `-z` and it takes the
# prompt as a value argument, so it is the sole user of the MAX_ARG_STRLEN
# guard since #1761 moved agy onto stdin)
# ---------------------------------------------------------------------------

_stub_hermes_echo() {
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/hermes" <<'EOF'
#!/bin/sh
printf 'hermes args:'
for arg in "$@"; do
    printf ' [%s]' "$arg"
done
printf '\n'
exit 0
EOF
    chmod +x "$stub_dir/hermes"
    export PATH="$stub_dir:$PATH"
}

@test "run_ai hermes: small prompt → passed as value argument, not stdin" {
    _source_module
    _stub_hermes_echo
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    run _ai_cli_run hermes "$f"
    assert_success
    assert_output --partial "hermes args: [-z] [review this diff]"
    refute_output --partial "[--file]"
    refute_output --partial "[exec]"
}

@test "run_ai hermes: prompt one byte under MAX_ARG_STRLEN (131071 bytes) → still succeeds, hermes invoked" {
    _source_module
    _stub_hermes_echo
    local f="$TEST_TEMP_HOME/almost-big.txt"
    # 131071 bytes — one under the guard's `-ge 131072` boundary.
    head -c 131071 /dev/zero | tr '\0' 'x' >"$f"

    run _ai_cli_run hermes "$f"
    assert_success
    assert_output --partial "hermes args: [-z]"
    refute_output --partial "over the 131072-byte argv limit"
}

@test "run_ai hermes: prompt at/over MAX_ARG_STRLEN (131072 bytes) → fails with clear message, hermes never invoked" {
    _source_module
    _stub_hermes_echo
    local f="$TEST_TEMP_HOME/big.txt"
    # 131072 bytes exactly — the guard's `-ge` boundary.
    head -c 131072 /dev/zero | tr '\0' 'x' >"$f"

    run _ai_cli_run hermes "$f"
    assert_failure
    assert_output --partial "over the 131072-byte argv limit"
    refute_output --partial "hermes args:"
}

@test "run_ai hermes: invokes hermes regardless of setup mode (#2069)" {
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/hermes" <<'EOF'
#!/bin/sh
echo "hermes RAN"
exit 0
EOF
    chmod +x "$stub_dir/hermes"
    export PATH="$stub_dir:$PATH"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    run _ai_cli_run hermes "$f"
    assert_success
    assert_output --partial "hermes RAN"
    refute_output --partial "internal-PC"
}

# ---------------------------------------------------------------------------
# _ai_cli_run — slow-CLI timeout bound (issue #1506). opencode and
# hermes routinely run 8-10 minutes and previously had no bounded exit path,
# so an ambient caller-side timeout could SIGKILL the tree before the
# `_rc -ne 0` gate in gh_pr_review() could skip Step 6 comment-posting.
# GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC keeps these fast instead of waiting 540s.
# ---------------------------------------------------------------------------

# Slow stub: sleeps, then prints the marker only if it survived the sleep.
# The marker's absence is the proof the process was killed, not merely raced.
_stub_slow_cli() {
    local name="$1" sleep_sec="$2"
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    cat >"$stub_dir/$name" <<EOF
#!/bin/sh
sleep $sleep_sec
echo "SLOW_CLI_REVIEW_OUTPUT"
exit 0
EOF
    chmod +x "$stub_dir/$name"
    export PATH="$stub_dir:$PATH"
}

# Fractional seconds (GNU timeout accepts them) keep these assertions on the
# real timeout/sleep interaction without paying whole seconds of wall-clock
# per test.
_assert_slow_cli_timeout() {
    local ai="$1"
    if ! command -v timeout >/dev/null 2>&1; then
        skip "coreutils timeout not available — wrapper degrades to unbounded"
    fi
    _source_module
    _stub_slow_cli "$ai" 0.3
    export GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC=0.1
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    run _ai_cli_run "$ai" "$f"
    assert_failure 124
    assert_output --partial "timed out after 0.1s"
    assert_output --partial "no review posted (issue #1506)"
    refute_output --partial "SLOW_CLI_REVIEW_OUTPUT"
}

_assert_slow_cli_within_bound() {
    local ai="$1"
    _source_module
    _stub_slow_cli "$ai" 0.1
    export GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC=10
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    run _ai_cli_run "$ai" "$f"
    assert_success
    assert_output --partial "SLOW_CLI_REVIEW_OUTPUT"
    refute_output --partial "timed out after"
}

@test "run_ai opencode: exceeding GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC kills the CLI, no output survives" {
    _assert_slow_cli_timeout opencode
}

@test "run_ai hermes: exceeding GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC kills the CLI, no output survives" {
    _assert_slow_cli_timeout hermes
}

@test "run_ai opencode: a CLI finishing inside the bound is unaffected by the timeout wrap" {
    _assert_slow_cli_within_bound opencode
}

@test "run_ai hermes: a CLI finishing inside the bound is unaffected by the timeout wrap" {
    _assert_slow_cli_within_bound hermes
}

# PR #1542 review (codex BLOCKER): the two tests above both `skip` whenever
# GNU `timeout` is unavailable, so the degrade-path itself — the branch stock
# macOS actually runs — had zero coverage on any machine. This exercises
# `_ai_cli_timeout` directly (not through `_ai_cli_run`, which
# needs no unrelated CLI/network mocking) with a PATH that has no `timeout`
# binary at all, regardless of what the real test host provides.
@test "_ai_cli_timeout: no timeout binary and no sleep on PATH still runs the wrapped command" {
    _source_module
    local no_timeout_dir="$TEST_TEMP_HOME/bin_no_timeout"
    mkdir -p "$no_timeout_dir"

    PATH="$no_timeout_dir" run _ai_cli_timeout 5 echo "degrade path ran"
    assert_success
    assert_output "degrade path ran"
}

# #2074: stock macOS has neither `timeout` nor `gtimeout`, so the POSIX
# fallback (background run + `sleep` watcher + kill) must still bound a hung
# lane. The PATH holds `sleep` and the stubs only — no timeout binary at all.
_stub_posix_timeout_path() {
    local dir="$TEST_TEMP_HOME/bin_posix_timeout"
    mkdir -p "$dir"
    local b
    for b in sleep mktemp rm; do ln -sf "$(command -v "$b")" "$dir/$b"; done
    printf '#!/bin/sh\nexec %s 30\necho SHOULD_NOT_PRINT\n' "$(command -v sleep)" >"$dir/hang"
    printf '#!/bin/sh\necho "fast ran"\nexit 3\n' >"$dir/fast"
    # #2077: the command's own pid, or a grandchild's pid, to a pidfile. The
    # grandchild drops the output pipe, or `run` would block on it for 30s.
    printf '#!/bin/sh\necho $$ >"%s"\nexec %s 30\n' "$dir/hangpid.pid" "$(command -v sleep)" >"$dir/hangpid"
    printf '#!/bin/sh\n%s 30 >/dev/null 2>&1 &\necho $! >"%s"\nwait\n' "$(command -v sleep)" "$dir/grandkid.pid" >"$dir/grandkid"
    chmod +x "$dir/hang" "$dir/fast" "$dir/hangpid" "$dir/grandkid"
    printf '%s' "$dir"
}

@test "_ai_cli_timeout: no timeout/gtimeout → POSIX fallback kills a hang with rc 124 (#2074)" {
    _source_module
    local dir start
    dir=$(_stub_posix_timeout_path)
    start=$SECONDS

    PATH="$dir" run _ai_cli_timeout 1 hang
    assert_failure 124
    refute_output --partial "SHOULD_NOT_PRINT"
    [ $((SECONDS - start)) -lt 10 ]
}

@test "_ai_cli_timeout: POSIX fallback passes through output and rc of a command inside the bound (#2074)" {
    _source_module
    local dir start
    dir=$(_stub_posix_timeout_path)
    start=$SECONDS

    PATH="$dir" run _ai_cli_timeout 20 fast
    assert_failure 3
    assert_output "fast ran"
    # The watcher is reaped, not left to sleep out its 20s.
    [ $((SECONDS - start)) -lt 10 ]
}

@test "_ai_cli_timeout: POSIX fallback kills a hang under zsh too (#2074)" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    local dir
    dir=$(_stub_posix_timeout_path)

    run zsh -f -c "DOTFILES_FORCE_INIT=1 source '${_BATS_REAL_DOTFILES_ROOT}/shell-common/functions/gh_pr_review.sh'; PATH='$dir'; _ai_cli_timeout 1 hang"
    assert_failure 124
    refute_output --partial "SHOULD_NOT_PRINT"
}

# #2077: true when $1's pidfile names a process still alive after ~2s; kills
# it so no test leaves a stray sleep behind whatever it asserts.
_posix_timeout_pid_alive() {
    local pid i
    pid=$(cat "$1" 2>/dev/null)
    [ -n "$pid" ] || return 1
    for i in 1 2 3 4 5 6 7 8 9 10; do
        kill -0 "$pid" 2>/dev/null || return 1
        sleep 0.2
    done
    kill -KILL "$pid" 2>/dev/null
    return 0
}

@test "_ai_cli_timeout: POSIX fallback kills the command's process group, grandchildren included (#2077)" {
    _source_module
    local dir alive=no
    dir=$(_stub_posix_timeout_path)

    PATH="$dir" run _ai_cli_timeout 1 grandkid
    _posix_timeout_pid_alive "$dir/grandkid.pid" && alive=yes
    assert_failure 124
    [ "$alive" = no ]
}

# Runs the fallback under shell $1 in its own session, sends the group INT
# (what a terminal Ctrl-C delivers, and not pre-ignored as for a `&` job),
# and asserts the command died and the wrapper returned 130.
_assert_posix_timeout_forwards_int() {
    command -v setsid >/dev/null 2>&1 || skip "setsid not installed"
    local shell_bin="$1" dir harness i pgid alive=no
    dir=$(_stub_posix_timeout_path)
    harness="$TEST_TEMP_HOME/int-harness.sh"
    cat >"$harness" <<HARNESS
. "${_BATS_REAL_DOTFILES_ROOT}/shell-common/functions/gh_pr_review.sh"
echo \$\$ >"$dir/harness.pid"
# Survive the group INT ourselves (zsh would die before recording rc).
trap : INT
PATH="$dir" _ai_cli_timeout 30 hangpid
echo "\$?" >"$dir/harness.rc"
HARNESS
    DOTFILES_FORCE_INIT=1 setsid --fork "$shell_bin" "$harness" </dev/null >/dev/null 2>&1
    for i in $(seq 1 50); do
        [ -s "$dir/hangpid.pid" ] && [ -s "$dir/harness.pid" ] && break
        sleep 0.1
    done
    pgid=$(ps -o pgid= -p "$(cat "$dir/harness.pid")" | tr -d ' ')
    [ -n "$pgid" ]
    kill -INT "-$pgid"
    for i in $(seq 1 50); do
        [ -s "$dir/harness.rc" ] && break
        sleep 0.1
    done
    _posix_timeout_pid_alive "$dir/hangpid.pid" && alive=yes
    [ "$alive" = no ]
    [ "$(cat "$dir/harness.rc")" = 130 ]
}

@test "_ai_cli_timeout: POSIX fallback forwards Ctrl-C (INT) to the command (#2077)" {
    _assert_posix_timeout_forwards_int bash
}

@test "_ai_cli_timeout: POSIX fallback forwards Ctrl-C (INT) under zsh too (#2077)" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    _assert_posix_timeout_forwards_int zsh
}

@test "_ai_cli_timeout: POSIX fallback expiry is rc 124 even when the watcher is cancelled mid-kill (#2077)" {
    _source_module
    local dir i
    dir=$(_stub_posix_timeout_path)
    # Widen the race window: every kill pauses after sending, so the main
    # shell cancels the watcher right after the watcher has killed the
    # command, where the old trap-swap logic lost the 124.
    kill() { builtin kill "$@"; local r=$?; sleep 0.3; return "$r"; }

    for i in 1 2 3 4 5; do
        PATH="$dir" run _ai_cli_timeout 0.2 hang
        [ "$status" -eq 124 ] || { unset -f kill; false; }
    done
    unset -f kill
}

@test "_ai_cli_timeout: POSIX fallback expiry is rc 124 under zsh when the watcher is cancelled mid-kill (#2077)" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    local dir
    dir=$(_stub_posix_timeout_path)

    run zsh -f -c "DOTFILES_FORCE_INIT=1 source '${_BATS_REAL_DOTFILES_ROOT}/shell-common/functions/gh_pr_review.sh'
kill() { builtin kill \"\$@\"; local r=\$?; sleep 0.3; return \$r; }
PATH='$dir'
for i in 1 2 3 4 5; do _ai_cli_timeout 0.2 hang; echo \"rc=\$?\"; done"
    assert_success
    assert_output "$(printf 'rc=124\n%.0s' 1 2 3 4 5)"
}

# ---------------------------------------------------------------------------
# _ai_cli_run — stderr temp file uses the SSOT allocator (issue #1286
# item 1). It used to call `mktemp` raw, so an unwritable /tmp aborted the
# whole review even though the module already had a safe fallback; and the
# fallback it does now use has to keep #1283's refuse-don't-clobber contract.
# ---------------------------------------------------------------------------

@test "run_ai: mktemp failure falls back to the safe \$\$ stderr path instead of aborting" {
    _source_module
    _stub_agy_echo
    _stub_mktemp_failing
    local fallback="/tmp/gh-pr-review-stderr.agy.$$"
    rm -f "$fallback"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    run _ai_cli_run agy "$f"
    assert_success
    assert_output --partial "agy reviewed: review this diff"
    # The success path still cleans the stderr file up after itself.
    [ ! -e "$fallback" ]
}

@test "run_ai: symlink pre-planted at the stderr fallback path → refuses, victim untouched" {
    _source_module
    _stub_agy_echo
    _stub_mktemp_failing
    local victim="$TEST_TEMP_HOME/victim.txt"
    printf 'original\n' >"$victim"
    local fallback="/tmp/gh-pr-review-stderr.agy.$$"
    rm -f "$fallback"
    ln -s "$victim" "$fallback"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    run _ai_cli_run agy "$f"
    assert_failure 1
    assert_output --partial "Could not create stderr temp file under /tmp"
    # Aborts before invoking the CLI — nothing is written through the link.
    refute_output --partial "agy reviewed"
    [ -L "$fallback" ]
    run cat "$victim"
    assert_output "original"
    rm -f "$fallback"
}

@test "run_ai: caller-supplied stderr path (\$4) is used instead of self-allocating" {
    # Issue #1294 — gh_pr_review now allocates this file itself so its
    # INT/TERM handler can delete it on Ctrl-C. A self-allocated path was a
    # local of this helper and leaked. Direct callers that pass nothing keep
    # the self-allocating behaviour (the two tests above cover that).
    _source_module
    local stub_dir="$TEST_TEMP_HOME/bin"
    mkdir -p "$stub_dir"
    printf '#!/bin/sh\necho boom >&2\nexit 3\n' >"$stub_dir/agy"
    chmod +x "$stub_dir/agy"
    export PATH="$stub_dir:$PATH"
    # mktemp fails, so a self-allocation would land on this predictable
    # path — asserting it never appears proves $4 short-circuited it.
    _stub_mktemp_failing
    local self_fb="/tmp/gh-pr-review-stderr.agy.$$"
    rm -f "$self_fb"

    local caller_path="$TEST_TEMP_HOME/caller-stderr.txt"
    : >"$caller_path"
    local f="$TEST_TEMP_HOME/prompt.txt"
    printf 'review this diff' >"$f"

    run _ai_cli_run agy "$f" "" "$caller_path"
    assert_failure 3
    assert_output --partial "full stderr saved to: $caller_path"
    [ ! -e "$self_fb" ]
    run cat "$caller_path"
    assert_output --partial "boom"
}

# ---------------------------------------------------------------------------
# zsh regression coverage for the noclobber fallback (issue #1286 item 4)
#
# This module is sourced by both bash/main.bash and zsh/main.zsh, but the
# #1283 symlink-rejection hardening was only ever exercised under bash —
# bats itself runs in bash, and the cases above call the allocator
# in-process. These mirror the key bash cases through `run_in_zsh`, which
# sources the real zsh/main.zsh (auto-loading this module) under `zsh -f`.
#
# Constraints of the harness worth knowing when editing these:
#   - the command string is wrapped in single quotes on the bats side, so
#     it may not contain single quotes itself;
#   - `$$` expands inside the zsh subprocess, so the fallback path carries
#     *its* PID, not the bats PID — each case cleans up its own path;
#   - zsh's `trap -p` prints nothing, so trap state is inspected with a
#     bare `trap` redirected to a file (a command substitution would come
#     back empty because zsh clears traps in subshells).
# ---------------------------------------------------------------------------

# Shared zsh preamble: stage a always-failing `mktemp` on PATH (forcing the
# allocator onto its `$$` fallback) and export `$fallback` for the case body.
_zsh_mktemp_stub_preamble() {
    cat <<'EOF'
mkdir -p "$HOME/bin"
printf "#!/bin/sh\nexit 1\n" > "$HOME/bin/mktemp"
chmod +x "$HOME/bin/mktemp"
export PATH="$HOME/bin:$PATH"
rehash 2>/dev/null || true
fallback="/tmp/gh-pr-review-out.$$"
EOF
}

@test "zsh: mktemp_safe refuses a pre-planted symlink at the fallback path, victim untouched" {
    run_in_zsh "$(_zsh_mktemp_stub_preamble)"'
        victim="$HOME/victim.txt"
        printf "original\n" > "$victim"
        rm -f "$fallback"
        ln -s "$victim" "$fallback"
        if _ai_cli_mktemp_safe "/tmp/gh-pr-review-out.XXXXXX"; then
            echo "ALLOCATED"
        else
            echo "REFUSED"
        fi
        [ -L "$fallback" ] && echo "LINK_INTACT"
        printf "victim=%s\n" "$(cat "$victim")"
        rm -f "$fallback"
    '
    assert_success
    assert_output --partial "REFUSED"
    refute_output --partial "ALLOCATED"
    assert_output --partial "LINK_INTACT"
    assert_output --partial "victim=original"
}

@test "zsh: mktemp_safe refuses a pre-planted regular file at the fallback path, content untouched" {
    run_in_zsh "$(_zsh_mktemp_stub_preamble)"'
        rm -f "$fallback"
        printf "squatted\n" > "$fallback"
        if _ai_cli_mktemp_safe "/tmp/gh-pr-review-out.XXXXXX"; then
            echo "ALLOCATED"
        else
            echo "REFUSED"
        fi
        printf "content=%s\n" "$(cat "$fallback")"
        rm -f "$fallback"
    '
    assert_success
    assert_output --partial "REFUSED"
    refute_output --partial "ALLOCATED"
    assert_output --partial "content=squatted"
}

@test "zsh: mktemp_safe on a clear fallback path → exclusive create succeeds" {
    run_in_zsh "$(_zsh_mktemp_stub_preamble)"'
        rm -f "$fallback"
        p=$(_ai_cli_mktemp_safe "/tmp/gh-pr-review-out.XXXXXX")
        [ "$?" -eq 0 ] && echo "ALLOCATED"
        [ "$p" = "$fallback" ] && echo "PATH_IS_FALLBACK"
        [ -f "$p" ] && echo "IS_REGULAR_FILE"
        [ -L "$p" ] && echo "IS_SYMLINK"
        rm -f "$fallback"
    '
    assert_success
    assert_output --partial "ALLOCATED"
    assert_output --partial "PATH_IS_FALLBACK"
    assert_output --partial "IS_REGULAR_FILE"
    refute_output --partial "IS_SYMLINK"
}

@test "zsh: mktemp_safe fallback file is mode 0600 even under a permissive umask" {
    run_in_zsh "$(_zsh_mktemp_stub_preamble)"'
        rm -f "$fallback"
        umask 022
        p=$(_ai_cli_mktemp_safe "/tmp/gh-pr-review-out.XXXXXX")
        printf "mode=%s\n" "$(stat -c "%a" "$p")"
        rm -f "$fallback"
    '
    assert_success
    assert_output --partial "mode=600"
}

@test "zsh: INT/TERM traps do not leak to the caller after a successful run" {
    # zsh runs gh_pr_review under `emulate -L sh`; confirm the trap reset
    # behaves there too rather than assuming sh emulation matches bash.
    run_in_zsh '
        mkdir -p "$HOME/bin"
        printf "#!/bin/sh\nexit 0\n" > "$HOME/bin/gh"
        printf "#!/bin/sh\necho REVIEW-OK\necho Verdict: LGTM\nexit 0\n" > "$HOME/bin/codex"
        chmod +x "$HOME/bin/gh" "$HOME/bin/codex"
        export PATH="$HOME/bin:$PATH"
        rehash 2>/dev/null || true
        _gh_pr_review_resolve_target_repo() { echo "owner/repo"; }
        _gh_pr_review_resolve_pr_number() { echo "1286"; }
        _gh_pr_review_fetch_meta() {
            echo "{\"state\":\"OPEN\",\"isDraft\":false,\"baseRefName\":\"main\",\"headRefName\":\"feat\"}"
        }
        _gh_pr_review_preflight_pr_state() { return 0; }
        _gh_pr_review_main --ai codex --no-post-comment 1286 >/dev/null 2>&1
        echo "rc=$?"
        trap > "$HOME/traps.after" 2>&1
        if grep -q PROMPT_FILE "$HOME/traps.after"; then
            echo "TRAP_LEAKED"
        else
            echo "TRAP_CLEAN"
        fi
    '
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "TRAP_CLEAN"
    refute_output --partial "TRAP_LEAKED"
}

# ---------------------------------------------------------------------------
# --user account resolution, non-interactive (#2226)
# ---------------------------------------------------------------------------

# A skill run is a non-interactive shell with DOTFILES_FORCE_INIT unset by
# the time `--user` is resolved. integrations/claude.sh returns early there
# (interactive guard), so the helper must source the guard-free
# tools/custom/lib/claude_accounts_auth.sh that defines
# _claude_resolve_account (#2146) instead.
@test "_ai_cli_resolve_claude_account: resolves --user in a non-interactive shell without DOTFILES_FORCE_INIT" {
    run bash --noprofile --norc -c "
        export SHELL_COMMON='${SHELL_COMMON}' HOME='${HOME}'
        DOTFILES_FORCE_INIT=1 . \"\$SHELL_COMMON/functions/gh_pr_review.sh\"
        unset DOTFILES_FORCE_INIT
        command -v _claude_resolve_account >/dev/null && echo preloaded
        CLAUDE_ENABLED_ACCOUNTS='work personal' _ai_cli_resolve_claude_account work
    "
    assert_success
    refute_output --partial "preloaded"
    assert_output "${HOME}/.claude-work"
}

@test "_ai_cli_resolve_claude_account: unknown --user lists the allowed accounts, non-interactive" {
    run bash --noprofile --norc -c "
        export SHELL_COMMON='${SHELL_COMMON}' HOME='${HOME}'
        DOTFILES_FORCE_INIT=1 . \"\$SHELL_COMMON/functions/gh_pr_review.sh\"
        unset DOTFILES_FORCE_INIT
        CLAUDE_ENABLED_ACCOUNTS='work personal' _ai_cli_resolve_claude_account nope
    "
    assert_failure
    assert_output "❌ Unknown claude account: 'nope' (allowed: work personal)"
}

@test "_ai_cli_resolve_claude_account: loads the whitelist when CLAUDE_ENABLED_ACCOUNTS is not inherited (#2226)" {
    run env -u CLAUDE_ENABLED_ACCOUNTS bash --noprofile --norc -c "
        export SHELL_COMMON='${SHELL_COMMON}' HOME='${HOME}'
        DOTFILES_FORCE_INIT=1 . \"\$SHELL_COMMON/functions/gh_pr_review.sh\"
        unset DOTFILES_FORCE_INIT
        _ai_cli_resolve_claude_account work
    "
    assert_success
    assert_output "${HOME}/.claude-work"
}

@test "_ai_cli_resolve_claude_account: resolves --user non-interactively under zsh (emulate -L sh branch)" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    run zsh -fc "
        export SHELL_COMMON='${SHELL_COMMON}' HOME='${HOME}'
        DOTFILES_FORCE_INIT=1 . \"\$SHELL_COMMON/functions/gh_pr_review.sh\"
        unset DOTFILES_FORCE_INIT CLAUDE_ENABLED_ACCOUNTS
        _ai_cli_resolve_claude_account work
    "
    assert_success
    assert_output "${HOME}/.claude-work"
}

@test "_ai_cli_resolve_claude_account: a shell-common without env/ (vendored copy) fails cleanly, no source error" {
    local sc="${TEST_TEMP_HOME}/vendored-shell-common"
    mkdir -p "$sc"
    ln -s "${SHELL_COMMON}/functions" "$sc/functions"
    ln -s "${SHELL_COMMON}/tools" "$sc/tools"
    ln -s "${SHELL_COMMON}/util" "$sc/util"
    run env -u CLAUDE_ENABLED_ACCOUNTS bash --noprofile --norc -c "
        export SHELL_COMMON='$sc' HOME='${HOME}'
        DOTFILES_FORCE_INIT=1 . \"\$SHELL_COMMON/functions/gh_pr_review.sh\" 2>/dev/null
        unset DOTFILES_FORCE_INIT
        _ai_cli_resolve_claude_account work
    "
    assert_failure
    assert_output "❌ Unknown claude account: 'work' (allowed: )"
}

@test "ux_error stand-in: a shell-common without tools/ux_lib still prints errors plainly (#2257)" {
    local sc="${TEST_TEMP_HOME}/no-uxlib-shell-common"
    mkdir -p "$sc"
    ln -s "${SHELL_COMMON}/functions" "$sc/functions"
    run bash --noprofile --norc -c "
        export SHELL_COMMON='$sc' HOME='${HOME}'
        DOTFILES_FORCE_INIT=1 . \"\$SHELL_COMMON/functions/gh_pr_review.sh\" 2>/dev/null
        unset DOTFILES_FORCE_INIT
        gh_pr_review_parse 1 --ai nope >/dev/null
    "
    assert_failure 2
    assert_output "Unknown --ai value: 'nope' (allowed: codex, agy, claude, claude-onprem, opencode, opencode-onprem, hermes, omp)"
    refute_output --partial "command not found"
}

@test "a missing lib module fails the source with 1 instead of half-loading (#2382)" {
    # A copy of the entry file whose own ../lib lacks gh_pr_review_run.sh, with
    # SHELL_COMMON pointing at the same incomplete tree.
    local sc="$TEST_TEMP_HOME/sc"
    mkdir -p "$sc/functions" "$sc/lib"
    cp "${_BATS_REAL_DOTFILES_ROOT}/shell-common/functions/gh_pr_review.sh" "$sc/functions/"
    cp "${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/ai_cli_registry.sh" \
        "${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/ai_cli_run.sh" \
        "${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/gh_pr_review_args.sh" "$sc/lib/"
    run bash -c "export SHELL_COMMON='$sc' DOTFILES_FORCE_INIT=1
        ux_error() { printf '%s\n' \"\$1\" >&2; }
        . '$sc/functions/gh_pr_review.sh'; echo SOURCE-RC=\$?"
    assert_output --partial "could not load $sc/lib/gh_pr_review_target.sh"
    assert_output --partial "SOURCE-RC=1"
}
